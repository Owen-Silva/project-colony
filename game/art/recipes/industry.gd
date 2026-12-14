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
## v0.2.1 workshops + public/private flag API: see the "Workshops" section at the end (build_workshops, FLAG_POLE, FLAG_HOIST, standard(), family_banner()).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")

const R_TURB := 72      # wind turbine: canvas 40 x 105, footprint rows 72..103, origin (20, 103)
const R_POLE := 36      # power pole: canvas 40 x 69, footprint rows 36..67, origin (20, 67)
const R_WELL := 24      # well: canvas 40 x 57, footprint rows 24..55, origin (20, 55)

## fx/turbine_rotor origin relative to building/wind_turbine's origin (art px).
const TURBINE_HUB := Vector2i(-3, -88)
## Wire attach point on building/power_pole relative to its origin: top of the left insulator.
const POLE_TOP := Vector2i(-10, -56)
## Both insulator tops (left, right), for a view that hangs two wires.
const POLE_TOPS := [Vector2i(-10, -56), Vector2i(10, -56)]
## Where a wire meets each powered kind, relative to building/<kind>'s origin (an insulator drawn there).
const WIRE_ANCHOR := {
	"power_pole": Vector2i(-10, -56),
	"coal_generator": Vector2i(-25, -65),
	"wind_turbine": Vector2i(11, -31),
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
## v0.2.3 modern industry lights, same LIT format. Kept apart from LIGHTS on purpose: night_overlay gates
## LIGHTS kinds by industry_view.lit() (powered generators only), while these shine whenever the building
## is done. night_overlay.LIT registers each as `"<kind>": Industry.LIGHTS_MODERN["<kind>"]`.
const LIGHTS_MODERN := {
	"steel_mill": [2.4, 0.7, 0.10, Vector2(0.9, 2.3)],
	"refinery": [2.6, 0.6, 0.14, Vector2(2.65, -0.6)],
}
## Redrawn (modern) kinds whose lit glass registers a night window band (s.windows).
const MODERN_WINDOWS := ["coal_generator", "machine_shop", "steel_mill", "refinery", "engine_works",
		"arms_factory", "vehicle_factory", "vehicle_depot"]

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
	s.add_anim("fx/turbine_rotor", _rotor_frames(), 8.0, true, Vector2i(24, 24))
	for k in ["machine_shop", "coal_generator"]:
		_windows(s, k)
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

# --- Modern look (v0.2.3 "clean and bright") ----------------------------------------------------------
# Stage 3-4 industry and power share one look: light warm concrete, pale steel, glass, flat clean roofs,
# crisp parapets and bright accent trims (doors, fascias, tank bands). Day glass is ICE blue; a share of
# panes shows the warm lit interior (FIRE[2..4], the colours the night grade glows inside s.windows).
# Keep BRASS[1], BRASS[2] and BRASS[4] off these buildings: inside a window box they read as glass at night.

## Concrete, 5 steps: seam, shade, body shade, wall, highlight (warm light grey to white).
static func _conc() -> Array:
	return [P.GRAVEL[1], P.GRAVEL[2], P.GRAVEL[3], P.WOOL[2], P.WOOL[3]]

## Near-white precast wall: lit top/left edge, warm-grey right edge and plinth, panel joints every `joint` px.
static func _wall(im: Image, x: int, y: int, w: int, h: int, joint: int = 8) -> void:
	Px.rect(im, x, y, w, h, P.WOOL[2])
	if joint > 0:
		for jx in range(x + joint, x + w - 2, joint):
			Px.rect(im, jx, y + 1, 1, h - 3, P.WOOL[1])
	Px.rect(im, x, y, w, 1, P.WOOL[3])
	Px.rect(im, x, y, 1, h, P.WOOL[3])
	Px.rect(im, x + w - 1, y, 1, h, P.GRAVEL[3])
	Px.rect(im, x, y + h - 2, w, 2, P.GRAVEL[3])
	Px.rect(im, x, y + h - 1, w, 1, P.GRAVEL[2])

## Pale steel cladding (ribbed): METAL[3] with ribs every 3 px, lit left edge, shaded right edge and foot.
static func _clad(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x, y, w, h, P.METAL[3])
	for rx in range(x + 2, x + w - 1, 3):
		Px.rect(im, rx, y + 1, 1, h - 2, P.METAL[2])
	Px.rect(im, x, y, w, 1, P.METAL[4])
	Px.rect(im, x, y, 1, h, P.METAL[4])
	Px.rect(im, x + w - 1, y, 1, h, P.METAL[2])
	Px.rect(im, x, y + h - 1, w, 1, P.METAL[2])

## Flat roof seen from above: pale parapet ring round a warm-grey membrane; the front fascia is an accent trim
## (ramp: index 1 = shade, 2 = body).
static func _roof_flat(im: Image, x: int, y: int, w: int, h: int, trim: Array) -> void:
	Px.rect(im, x, y, w, h, P.WOOL[2])
	Px.rect(im, x + 2, y + 2, w - 4, maxi(1, h - 5), P.GRAVEL[3])
	Px.rect(im, x + 2, y + 2, w - 4, 1, P.GRAVEL[2])
	Px.rect(im, x, y, w, 1, P.WOOL[3])
	Px.rect(im, x, y, 1, h, P.WOOL[3])
	Px.rect(im, x, y + h - 2, w, 2, trim[2])
	Px.rect(im, x, y + h - 1, w, 1, trim[1])

## Ribbon of glass panes `pw` wide with 1 px pale-steel mullions. Day glass: ICE blue with a glint; a pane
## whose hash < `lit` shows the warm lit interior instead (FIRE glass: it glows at night).
static func _glass(im: Image, x: int, y: int, w: int, h: int, pw: int, lit: float, seed: int) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 2, P.METAL[2])
	Px.rect(im, x - 1, y - 1, w + 2, 1, P.METAL[3])
	var i := 0
	var px := x
	while px < x + w:
		var cw := mini(pw, x + w - px)
		if Px.rand01(i, seed, 41) < lit:
			Px.rect(im, px, y, cw, h, P.FIRE[3])
			var lo := maxi(1, h / 3)
			Px.rect(im, px, y + h - lo, cw, lo, P.FIRE[2])
			Px.put(im, px, y, P.FIRE[4])
			if cw > 2 and h > 2:
				Px.put(im, px + 1, y, P.FIRE[4])
		else:
			Px.rect(im, px, y, cw, h, P.ICE[1])
			Px.rect(im, px, y + h - 1, cw, 1, P.ICE[0])
			Px.rect(im, px, y, cw, 1, P.ICE[2])
			if cw > 2 and h > 3:
				Px.put(im, px + cw - 2, y + 1, P.ICE[3])
				Px.put(im, px + cw - 3, y + 2, P.ICE[2])
		px += cw
		if px < x + w:
			Px.rect(im, px, y, 1, h, P.METAL[2])
			px += 1
		i += 1

## Roll-up door: pale steel frame + head box, slatted leaf in an accent ramp (>= 4 steps).
static func _rollup(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x - 1, y - 3, w + 2, h + 3, P.METAL[2])
	Px.rect(im, x - 1, y - 3, w + 2, 2, P.METAL[3])
	Px.rect(im, x - 1, y - 3, w + 2, 1, P.METAL[4])
	Px.rect(im, x, y, w, h, ramp[2])
	for sy in range(y + 1, y + h - 1, 2):
		Px.rect(im, x, sy, w, 1, ramp[1])
	Px.rect(im, x, y, 1, h, ramp[3])
	Px.rect(im, x, y + h - 1, w, 1, ramp[0])

## Upright cylinder (stack, column, tank) shaded by column: lit left, darker right. Uses the ramp's top 4 steps.
static func _cyl(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	var n := ramp.size()
	for i in w:
		var t := (i + 0.5) / w
		var k := n - 1 if t < 0.26 else (n - 2 if t < 0.66 else (n - 3 if t < 0.9 else n - 4))
		Px.rect(im, x + i, y, 1, h, ramp[k])

## Small yellow warning triangle with a dark bolt; (x, y) = top-left of a 9 x 8 sign.
static func _bolt_sign(im: Image, x: int, y: int) -> void:
	Px.poly(im, B._pv([x + 4, y, x + 9, y + 8, x, y + 8]), P.INK_SOFT)
	Px.poly(im, B._pv([x + 4.5, y + 1.5, x + 8, y + 7.5, x + 1, y + 7.5]), P.BRASS[3])
	Px.put(im, x + 5, y + 3, P.INK)
	Px.put(im, x + 4, y + 4, P.INK)
	Px.rect(im, x + 4, y + 5, 2, 1, P.INK)
	Px.put(im, x + 4, y + 6, P.INK)

## Yellow/dark hazard chevrons (bollard bands, kerb edges), stripes 2 px, slanting right.
static func _hazard(im: Image, x: int, y: int, w: int, h: int) -> void:
	for yy in h:
		for xx in w:
			Px.put(im, x + xx, y + yy, P.BRASS[3] if (xx + yy) % 4 < 2 else P.INK_SOFT)

## Modern insulator: pale-blue glass discs on a steel pin; (x, y) = top-left, 5 x 6; top pixel (x + 2, y).
static func _insulator2(im: Image, x: int, y: int) -> void:
	var l := B._lay(im)
	Px.rect(l, x + 1, y, 3, 1, P.ICE[3])
	Px.rect(l, x, y + 1, 5, 1, P.ICE[2])
	Px.rect(l, x + 1, y + 2, 3, 1, P.ICE[1])
	Px.rect(l, x, y + 3, 5, 1, P.ICE[2])
	Px.put(l, x, y + 1, P.ICE[3])
	Px.put(l, x, y + 3, P.ICE[3])
	Px.rect(l, x + 3, y + 1, 2, 1, P.ICE[1])
	Px.rect(l, x + 3, y + 3, 2, 1, P.ICE[1])
	Px.rect(l, x + 2, y + 4, 1, 2, P.METAL[2])
	B._stamp(im, l)

## Rooftop plant box (HVAC): pale steel box with a fan grille seen from above. (x, y) top-left, w x h.
static func _hvac(im: Image, x: int, y: int, w: int, h: int) -> void:
	var l := B._lay(im)
	B._box(l, x, y, w, h, P.METAL[4], P.METAL[3], P.METAL[2])
	var r := minf(w, h - 2) * 0.32
	Px.ellipse(l, x + w * 0.5, y + (h - 2) * 0.5 + 0.5, r + 0.6, r * 0.7 + 0.6, P.METAL[1])
	Px.ellipse(l, x + w * 0.5, y + (h - 2) * 0.5 + 0.5, r - 0.4, r * 0.7 - 0.3, P.METAL[2])
	Px.rect(l, x, y + h - 2, w, 2, P.METAL[2])
	B._stamp(im, l)

## Steel flag pole for the modern workshops: same geometry as _pole (two 1 px columns from FLAG_POLE[kind]
## down to foot_y, a 2 x 2 knob above), in pale steel with a bright finial.
static func _pole_steel(im: Image, o: Vector2i, kind: String, foot_y: int) -> void:
	var t: Vector2i = o + FLAG_POLE[kind]
	var l := B._lay(im)
	Px.rect(l, t.x - 1, t.y, 1, foot_y - t.y, P.METAL[4])
	Px.rect(l, t.x, t.y, 1, foot_y - t.y, P.METAL[2])
	Px.rect(l, t.x - 1, t.y - 2, 2, 2, P.METAL[4])
	Px.put(l, t.x, t.y - 1, P.METAL[3])
	B._stamp(im, l)

## Tapered upright shell (furnace, tower): rows from y0 to y1, radius r0 -> r1, column-shaded with `ramp`;
## rows inside any [ya, yb) of `bands` use `bramp` instead (painted rings follow the taper).
static func _taper(im: Image, cx: float, y0: int, y1: int, r0: float, r1: float, ramp: Array, bands: Array = [], bramp: Array = []) -> void:
	for y in range(y0, y1):
		var r := lerpf(r0, r1, float(y - y0) / maxf(1.0, float(y1 - y0 - 1)))
		var rp: Array = ramp
		for b: Array in bands:
			if y >= b[0] and y < b[1]:
				rp = bramp
		var n := rp.size()
		for x in range(int(round(cx - r)), int(round(cx + r))):
			var t := (x + 0.5 - (cx - r)) / (2.0 * r)
			var k := n - 1 if t < 0.26 else (n - 2 if t < 0.66 else (n - 3 if t < 0.9 else n - 4))
			Px.put(im, x, y, rp[k])

## Red-and-white banded concrete stack: (x, top) = shaft top-left, w x h; steel cap with a dark mouth.
static func _band_stack(im: Image, x: int, top: int, w: int, h: int) -> void:
	var l := B._lay(im)
	_cyl(l, x, top, w, h, _conc())
	for by in [top + 2, top + 12]:
		_cyl(l, x, by, w, 5, P.ROOF)
	for ly in range(top + 22, top + h, 9):
		Px.rect(l, x, ly, w, 1, P.GRAVEL[3])
	B._stamp(im, l)
	var c := B._lay(im)
	B._box(c, x - 1, top - 4, w + 2, 5, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(c, x, top - 4, w, 1, P.INK_SOFT)
	B._stamp(im, c)

## Horizontal pipe 3 px thick in a ramp (>= 4 steps): lit top, body, shaded underside.
static func _pipe_h(im: Image, x: int, y: int, w: int, ramp: Array = P.METAL) -> void:
	var n := ramp.size()
	Px.rect(im, x, y, w, 1, ramp[n - 1])
	Px.rect(im, x, y + 1, w, 1, ramp[n - 2])
	Px.rect(im, x, y + 2, w, 1, ramp[n - 3])

## Upright storage tank in 3/4 view: (cx, ty) = centre of the roof ellipse, rx = radius, h = wall height.
## Wall column-shaded in `ramp`; an accent band (4-step ramp) `bh` px tall at band_y follows the front curve.
static func _tank(im: Image, cx: float, ty: float, rx: float, h: float, ramp: Array, band: Array, band_y: float, bh: int) -> void:
	var l := B._lay(im)
	var ry := maxf(2.0, rx * 0.42)
	var n := ramp.size()
	var nb := band.size()
	for xi in range(int(floor(cx - rx)), int(ceil(cx + rx))):
		var u := (xi + 0.5 - cx) / rx
		if absf(u) >= 1.0:
			continue
		var arc := ry * sqrt(1.0 - u * u)
		var t := (u + 1.0) * 0.5
		var k := 3 if t < 0.26 else (2 if t < 0.66 else (1 if t < 0.9 else 0))
		var y0 := int(round(ty))
		var y1 := int(round(ty + h + arc))
		Px.rect(l, xi, y0, 1, y1 - y0 + 1, ramp[n - 4 + k])
		Px.put(l, xi, y1, ramp[n - 4])
		if nb >= 4 and bh > 0:
			Px.rect(l, xi, int(round(band_y + arc)), 1, bh, band[nb - 4 + k])
	Px.ellipse(l, cx, ty, rx - 0.3, ry, P.GRAVEL[3])
	Px.ellipse(l, cx - rx * 0.12, ty - ry * 0.12, rx * 0.84, ry * 0.78, ramp[n - 2])
	Px.ellipse(l, cx - rx * 0.3, ty - ry * 0.3, rx * 0.45, ry * 0.4, ramp[n - 1])
	B._stamp(im, l)

## Distillation column: white cylinder centred on cx (w wide) from a domed cap at `top` down to y1, one accent
## band under the cap, walkway rings with railings every 20 px and a ladder up the lit side.
static func _column(im: Image, cx: int, top: int, w: int, y1: int, band: Array) -> void:
	var l := B._lay(im)
	var x := cx - w / 2
	Px.ellipse(l, x + w * 0.5, top + 3.0, w * 0.5, 3.0, P.WOOL[2])
	Px.ellipse(l, x + w * 0.5 - 1.0, top + 2.5, w * 0.5 - 2.0, 1.8, P.WOOL[3])
	_cyl(l, x, top + 3, w, y1 - top - 3, _conc())
	_cyl(l, x, top + 8, w, 3, band)
	Px.rect(l, x + 1, top + 14, 1, y1 - top - 14, P.METAL[2])
	Px.rect(l, x + 3, top + 14, 1, y1 - top - 14, P.METAL[2])
	for ly in range(top + 15, y1, 3):
		Px.put(l, x + 2, ly, P.METAL[2])
	for ry in range(top + 22, y1 - 8, 20):
		Px.rect(l, x - 2, ry - 3, w + 4, 1, P.METAL[2])
		for px in range(x - 2, x + w + 2, 3):
			Px.rect(l, px, ry - 3, 1, 3, P.METAL[2])
		Px.rect(l, x - 2, ry, w + 4, 1, P.METAL[4])
		Px.rect(l, x - 2, ry + 1, w + 4, 1, P.METAL[2])
	B._stamp(im, l)

# --- Coal generator (2x2) ------------------------------------------------------------------------------

## Coal generator (modern): a white power hall with a ribbon window, a teal roll-up door under a yellow bolt
## sign and a rooftop plant box; beside it a pale steel boiler house (lit gauge, glowing firing port) from
## which a tall red-and-white banded concrete stack rises. Coal waits in a neat concrete bunker out front.
## Wire insulator on a mast at the back of the roof (WIRE_ANCHOR). Returns [image, emissive layer].
static func _coal_generator(seed: int) -> Array:
	var im := B._canvas(2, 2, B.R2)
	var em := B._lay(im)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	# stack (back right): banded concrete, top centred on canvas x 52 (industry_view GEN_STACK)
	var sk := B._lay(im)
	_cyl(sk, 46, 8, 12, 56, _conc())
	for by in [10, 22]:
		_cyl(sk, 46, by, 12, 6, P.ROOF)
	Px.rect(sk, 46, 30, 12, 1, P.GRAVEL[3])
	Px.rect(sk, 46, 44, 12, 1, P.GRAVEL[3])
	for ly in range(32, 62, 3):
		Px.put(sk, 56, ly, P.GRAVEL[1])
	B._stamp(im, sk)
	var skc := B._lay(im)
	B._box(skc, 45, 4, 14, 5, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(skc, 46, 4, 12, 1, P.INK_SOFT)
	B._stamp(im, skc)
	# wire mast + insulator at the back of the hall roof
	var ip := B._lay(im)
	Px.rect(ip, 10, 36, 2, 8, P.METAL[3])
	Px.rect(ip, 10, 36, 1, 8, P.METAL[4])
	B._stamp(im, ip)
	_insulator2(im, 9, 31)
	# power hall: flat roof + white wall
	var rf := B._lay(im)
	_roof_flat(rf, 2, 42, 40, 12, P.CLOTH_TEAL)
	B._stamp(im, rf)
	_hvac(im, 18, 44, 12, 7)
	var wall := B._lay(im)
	_wall(wall, 3, 54, 38, 40, 9)
	_glass(wall, 6, 58, 32, 5, 4, 0.4, seed + 3)
	_bolt_sign(wall, 23, 66)
	_rollup(wall, 21, 78, 13, 15, P.CLOTH_TEAL)
	B._stamp(im, wall)
	# boiler house: pale steel cladding under a flat roof, firing port + gauge on the front
	var bh := B._lay(im)
	_roof_flat(bh, 38, 58, 32, 9, P.ROOF)
	B._stamp(im, bh)
	var bw := B._lay(im)
	_clad(bw, 40, 67, 28, 27)
	Px.rect(bw, 40, 92, 28, 2, P.GRAVEL[3])
	B._box(bw, 47, 81, 17, 10, P.METAL[2], P.METAL[1], P.METAL[0])
	Px.rect(bw, 48, 84, 15, 4, P.INK)
	var glow := B._lay(im)
	Px.rect(glow, 49, 85, 13, 2, P.FIRE[2])
	Px.rect(glow, 51, 85, 9, 1, P.FIRE[3])
	Px.rect(glow, 54, 85, 3, 1, P.FIRE[4])
	for gx in range(49, 62, 3):
		Px.put(glow, gx, 86, P.FIRE[1])
	bw.blend_rect(glow, full, Vector2i.ZERO)
	em.blend_rect(glow, full, Vector2i.ZERO)
	Px.rect(bw, 48, 89, 15, 1, P.METAL[3])
	B._stamp(im, bw)
	var gg := B._lay(im)
	Px.ellipse(gg, 48.0, 74.0, 4.6, 4.6, P.METAL[1])
	var face := B._lay(im)
	Px.ellipse(face, 48.0, 74.0, 3.4, 3.4, P.WOOL[3])
	Px.rect(face, 47, 71, 2, 1, P.WOOL[1])
	Px.line(face, 48, 74, 50, 72, P.CLOTH_RED[2])
	Px.put(face, 48, 74, P.INK_SOFT)
	gg.blend_rect(face, full, Vector2i.ZERO)
	em.blend_rect(face, full, Vector2i.ZERO)
	B._stamp(im, gg)
	# steam vent pipe on the boiler roof
	var vp := B._lay(im)
	_cyl(vp, 62, 50, 4, 10, P.METAL)
	B._box(vp, 61, 48, 6, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	B._stamp(im, vp)
	# coal bunker (front left): concrete bin, coal heaped inside
	_heap(im, 11.0, 90.0, 16.0, 9.0, _coal_ramp(), P.METAL[3], seed + 31, P.INK)
	var bk := B._lay(im)
	_wall(bk, 2, 88, 18, 8, 6)
	Px.rect(bk, 2, 88, 18, 1, P.WOOL[3])
	_hazard(bk, 3, 89, 16, 1)
	B._stamp(im, bk)
	return [im, em]

# --- Wind turbine (1x1) --------------------------------------------------------------------------------

## Wind turbine (modern): slender white tapered tower on a round concrete pad, a teal base band and service
## door, a white nacelle up top (the 3-blade rotor is fx/turbine_rotor, drawn on top at TURBINE_HUB) and a
## small transformer box at the foot carrying the wire insulator (WIRE_ANCHOR).
static func _wind_turbine(_seed: int) -> Image:
	var im := B._canvas(1, 1, R_TURB)   # 40 x 105, footprint rows 72..103, origin (20, 103)
	var pad := B._lay(im)
	Px.ellipse(pad, 20.0, 98.5, 13.0, 4.5, P.GRAVEL[2])
	Px.ellipse(pad, 19.5, 97.5, 12.0, 3.5, P.GRAVEL[3])
	Px.ellipse(pad, 18.0, 97.0, 8.0, 2.0, P.WOOL[2])
	B._stamp(im, pad)
	var tw := B._lay(im)
	for y in range(17, 98):
		var t := float(y - 17) / 80.0
		var half := 1.6 + 2.4 * t
		var x0 := roundi(20.0 - half)
		var x1 := roundi(20.0 + half)
		var w := x1 - x0
		Px.rect(tw, x0, y, w, 1, P.WOOL[2])
		Px.rect(tw, x0, y, maxi(1, w / 4), 1, P.WOOL[3])
		Px.rect(tw, x1 - maxi(1, w / 4), y, maxi(1, w / 4), 1, P.GRAVEL[3])
	for y in range(84, 92):
		var t := float(y - 17) / 80.0
		var half := 1.6 + 2.4 * t
		var x0 := roundi(20.0 - half)
		var x1 := roundi(20.0 + half)
		_cyl(tw, x0, y, x1 - x0, 1, P.CLOTH_TEAL)
	Px.rect(tw, 18, 91, 4, 6, P.METAL[2])
	Px.rect(tw, 18, 91, 4, 1, P.METAL[3])
	Px.put(tw, 20, 94, P.METAL[4])
	B._stamp(im, tw)
	var nc := B._lay(im)
	B._rrect(nc, 15, 10, 16, 10, 3.0, P.WOOL[2])
	Px.rect(nc, 17, 10, 12, 1, P.WOOL[3])
	Px.rect(nc, 15, 12, 1, 6, P.WOOL[3])
	Px.rect(nc, 17, 18, 12, 1, P.GRAVEL[3])
	Px.rect(nc, 30, 12, 1, 6, P.GRAVEL[3])
	Px.rect(nc, 24, 13, 5, 1, P.WOOL[1])
	Px.rect(nc, 24, 15, 5, 1, P.WOOL[1])
	B._stamp(im, nc)
	var tb := B._lay(im)
	B._box(tb, 27, 88, 9, 9, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(tb, 28, 95, 7, 1, P.METAL[2])
	Px.rect(tb, 29, 90, 3, 2, P.BRASS[3])
	Px.rect(tb, 30, 77, 2, 11, P.METAL[3])
	Px.rect(tb, 30, 77, 1, 11, P.METAL[4])
	B._stamp(im, tb)
	_insulator2(im, 29, 72)
	return im

## fx/turbine_rotor: 3 white blades with red tips round a white spinner, 8 frames over 1/3 turn (the rotor's
## symmetry, so the loop is seamless). 48 x 48, origin = hub (24, 24).
static func _rotor_frames() -> Array:
	var frames: Array = []
	var c := Vector2(24.0, 24.0)
	for f in 8:
		var im := Px.img(48, 48)
		var a0 := -PI / 2.0 + (TAU / 3.0) * f / 8.0
		for i in 3:
			var a := a0 + i * TAU / 3.0
			var d := Vector2(cos(a), sin(a))
			var n := Vector2(-sin(a), cos(a))
			var lit := d.dot(Vector2(-0.6, -0.8)) > -0.3
			var q := PackedVector2Array([c + d * 3.0 - n * 1.0, c + d * 20.5 - n * 0.4, c + d * 22.5,
					c + d * 20.5 + n * 0.9, c + d * 8.0 + n * 2.6, c + d * 3.0 + n * 1.8])
			Px.poly(im, q, P.WOOL[3] if lit else P.WOOL[2])
			var e0 := c + d * 7.0 + n * 2.2
			var e1 := c + d * 20.0 + n * 0.6
			Px.line(im, roundi(e0.x), roundi(e0.y), roundi(e1.x), roundi(e1.y), P.GRAVEL[3])
			var tip := PackedVector2Array([c + d * 18.5 - n * 0.6, c + d * 22.5, c + d * 18.5 + n * 1.2])
			Px.poly(im, tip, P.ROOF[2])
		Px.shaded_ellipse(im, c.x, c.y, 3.2, 3.2, P.WOOL, 0, 3)
		Px.put(im, 24, 24, P.WOOL[1])
		B._outline(im, P.INK)
		frames.append(im)
	return frames

# --- Power pole (1x1) ----------------------------------------------------------------------------------

## Power pole (modern): tapered pale steel monopole on a concrete collar, a steel crossarm with braces and two
## glass disc insulators (POLE_TOPS), a pole-mounted transformer can and a small warning plate.
static func _power_pole(_seed: int) -> Image:
	var im := B._canvas(1, 1, R_POLE)        # 40 x 69, footprint rows 36..67, origin (20, 67)
	var pd := B._lay(im)
	Px.ellipse(pd, 20.0, 65.5, 7.0, 2.6, P.GRAVEL[2])
	Px.ellipse(pd, 19.5, 65.0, 6.0, 2.0, P.GRAVEL[3])
	B._stamp(im, pd)
	var pl := B._lay(im)
	for y in range(13, 64):
		var half := 1.5 + 1.0 * float(y - 13) / 51.0
		var x0 := roundi(20.0 - half)
		var x1 := roundi(20.0 + half)
		_cyl(pl, x0, y, x1 - x0, 1, P.METAL)
	Px.rect(pl, 18, 12, 4, 1, P.METAL[4])
	B._box(pl, 16, 58, 8, 6, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	_hazard(pl, 18, 46, 4, 3)
	B._stamp(im, pl)
	var arm := B._lay(im)
	B._box(arm, 6, 17, 28, 4, P.METAL[4], P.METAL[3], P.METAL[2])
	B._stamp(im, arm)
	var bc := B._lay(im)
	Px.line(bc, 11, 21, 17, 27, P.METAL[2])
	Px.line(bc, 28, 21, 22, 27, P.METAL[2])
	B._stamp(im, bc)
	var tf := B._lay(im)
	_cyl(tf, 23, 30, 6, 10, P.METAL)
	Px.rect(tf, 23, 30, 6, 1, P.METAL[4])
	Px.rect(tf, 23, 34, 6, 1, P.METAL[2])
	Px.rect(tf, 22, 32, 1, 3, P.METAL[2])
	B._stamp(im, tf)
	_insulator2(im, 8, 11)
	_insulator2(im, 28, 11)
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

# === v0.2.1 workshops + flags (lane v021-art-L15 workshops) =============================================
##
## WORKSHOPS. build_workshops(s, seed) registers building/<kind> + building/<kind>.shadow for every kind in
## WORKSHOP_SPEC (and building/<kind>.glow for smithy, steel_mill, refinery: emissive pixels only, same canvas
## and origin, like smelter.glow). It is separate from build(): nothing here changes a stage 3 sprite.
## Canvas = B._canvas(w, h, rise), origin = B._origin(w, h, rise) (bottom-centre of the footprint).
##
## FLAG API (spec 10.3: public workshops fly the brass government standard, family-owned ones fly the family's
## swallow-tail pennant; the depot is public only). Every workshop sprite has a bare wooden flag pole (brass
## knob, no cloth) at the back left, tall enough that the flag clears the roofline. The view draws the flag:
##   flag image at  building origin + FLAG_POLE[kind] - FLAG_HOIST   (top-left corner of the flag image)
##   FLAG_POLE[kind]  pole-top pixel relative to the origin (the top pixel of the pole's right wood column).
##   FLAG_HOIST       hoist point inside the flag image; the cloth's top-left pixel lands right beside the pole.
##   standard() -> Image                     the government standard (square brass flag hung from a crossbar,
##                                           dark crown, dagged fringe). Cached: do not modify the image.
##   family_banner(crest, number) -> Image   the family pennant: same cloth, notch, crest ramp and number as
##                                           CitizensArt.banner(n) (number % 100), without the pole. Cached per
##                                           (crest, number). Also used by the delivery cart (vehicle lane).
## Both flags are FLAG_SIZE (15 x 14) with column 0 left transparent (the pole shows there). Their shapes
## differ (square + crossbar + fringe vs short notched pennant) so they read without colour at 1x.

## citizens_art.gd (CitizensArt.banner, ramp, _digit) is loaded lazily, not preloaded: it preloads ui/cit_ui.gd,
## whose chain (menu_bar -> inventory) preloads game/art/art.gd, which loads this file: a preload here would
## close that cycle and drag the UI scripts into every art bake.
const CIT_ART_PATH := "res://game/art/citizens_art.gd"

static func _cit_art():
	return load(CIT_ART_PATH)

## kind -> [w, h, rise] (footprint in tiles, headroom in px).
const WORKSHOP_SPEC := {
	"smithy": [2, 2, 33],             # canvas 72 x 98,   origin (36, 96)
	"powder_mill": [2, 2, 33],        # canvas 72 x 98,   origin (36, 96)
	"arsenal": [3, 3, 44],            # canvas 104 x 141, origin (52, 139)
	"steel_mill": [3, 3, 56],         # canvas 104 x 153, origin (52, 151)
	"refinery": [3, 3, 56],           # canvas 104 x 153, origin (52, 151)
	"engine_works": [3, 3, 44],       # canvas 104 x 141, origin (52, 139)
	"arms_factory": [4, 3, 48],       # canvas 136 x 145, origin (68, 143)
	"vehicle_factory": [4, 4, 40],    # canvas 136 x 169, origin (68, 167)
	"vehicle_depot": [3, 4, 36],         # canvas 104 x 165, origin (52, 163)
}
## Kinds with a .glow sprite.
const WORKSHOP_GLOW := ["smithy", "steel_mill", "refinery"]
## Pole-top pixel (top of the right wood column) relative to building/<kind>'s origin.
const FLAG_POLE := {
	"smithy": Vector2i(-26, -82),
	"powder_mill": Vector2i(-27, -88),
	"arsenal": Vector2i(-38, -125),
	"steel_mill": Vector2i(-40, -127),
	"refinery": Vector2i(-40, -125),
	"engine_works": Vector2i(-40, -121),
	"arms_factory": Vector2i(-56, -125),
	"vehicle_factory": Vector2i(-54, -137),
	"vehicle_depot": Vector2i(-33, -153),
}
## Hoist point inside a flag image: draw the flag at origin + FLAG_POLE[kind] - FLAG_HOIST.
const FLAG_HOIST := Vector2i(0, 1)
const FLAG_SIZE := Vector2i(15, 14)

static var _flag_std: Image = null
static var _flag_fam := {}

static func build_workshops(s, seed: int) -> void:
	for kind: String in WORKSHOP_SPEC:
		var sp: Array = WORKSHOP_SPEC[kind]
		var w: int = sp[0]
		var h: int = sp[1]
		var rise: int = sp[2]
		var res: Array = _workshop(kind, seed)
		var im: Image = res[0]
		B._add(s, "building/" + kind, im, w, h, rise, 14 + 12 * h)
		if res.size() > 1:
			s.add("building/" + kind + ".glow", _glow(im, res[1]), B._origin(w, h, rise))
		_windows(s, kind)
	B._add(s, "building/oil_pump", _oil_pump(seed), 2, 2, B.R2, 30)

## Night window band (bbox of the lit FIRE glass) for a redrawn kind, if it has lit glass.
static func _windows(s, kind: String) -> void:
	var name := "building/" + kind
	if not MODERN_WINDOWS.has(kind) or not s.images.has(name):
		return
	var r: Rect2i = B._window_band(s.images[name], s.origins[name])
	if r.size.x > 0 and r.size.y > 0:
		s.windows[name] = r

## [image] or [image, emissive layer] for one workshop kind (not yet outlined; B._add does that).
static func _workshop(kind: String, seed: int) -> Array:
	match kind:
		"smithy": return _smithy(seed)
		"powder_mill": return [_powder_mill(seed)]
		"arsenal": return [_arsenal(seed)]
		"steel_mill": return _steel_mill(seed)
		"refinery": return _refinery(seed)
		"engine_works": return [_engine_works(seed)]
		"arms_factory": return [_arms_factory(seed)]
		"vehicle_factory": return [_vehicle_factory(seed)]
		"vehicle_depot": return [_depot(seed)]
	return [Px.img(8, 8)]

# --- Flags -----------------------------------------------------------------------------------------------

## Crown emblem on the standard, rows top to bottom at cloth x 3..9, y 4..8 ("J" = jewel).
const _CROWN := ["X..X..X", "XX.X.XX", "XXXXXXX", "XXXJXXX", "XXXXXXX"]

static func standard() -> Image:
	if _flag_std != null:
		return _flag_std
	var im := Px.img(FLAG_SIZE.x, FLAG_SIZE.y)
	Px.rect(im, 1, 1, 12, 1, P.WOOD[2])               # crossbar the cloth hangs from
	im.set_pixel(13, 1, P.BRASS[3])                    # finial on its tip
	for y in range(2, 12):
		for x in range(1, 13):
			var tone := 2
			if y == 2:
				tone = 3                               # lit top edge
			elif y >= 10 or x == 1:
				tone = 1
			im.set_pixel(x, y, P.BRASS[tone])
	for x in [1, 2, 4, 5, 7, 8, 10, 11]:               # dagged fringe
		im.set_pixel(x, 12, P.BRASS[1])
	for ry in _CROWN.size():
		var row: String = _CROWN[ry]
		for k in row.length():
			if row[k] == "X":
				im.set_pixel(3 + k, 4 + ry, P.BRASS[0])
			elif row[k] == "J":
				im.set_pixel(3 + k, 4 + ry, P.BRASS[4])
	Px.outline(im, P.INK)
	_clear_hoist(im)
	_flag_std = im
	return im

static func family_banner(crest: int, number: int) -> Image:
	var key := "%d:%d" % [crest, number]
	if _flag_fam.has(key):
		return _flag_fam[key]
	var im := Px.img(FLAG_SIZE.x, FLAG_SIZE.y)
	var ca = _cit_art()
	var r: Array = ca.ramp(crest)
	# CitizensArt.banner's pennant shifted by (-2, -2): cloth x 1..10, y 1..10, notch in the fly end
	for y in range(1, 11):
		for x in range(1, 11):
			if (x == 10 and y >= 4 and y <= 7) or (x == 9 and y >= 5 and y <= 6):
				continue
			var tone := 2
			if y == 1:
				tone = 3
			elif y >= 9 or x == 1:
				tone = 1
			im.set_pixel(x, y, r[tone])
	var num := posmod(number, 100)
	var ink: Color = P.WHITE if ca._lum(r[2]) < 0.55 else P.INK
	if num >= 10:
		ca._digit(im, num / 10, 2, 3, ink)
		ca._digit(im, num % 10, 6, 3, ink)
	else:
		ca._digit(im, num, 4, 3, ink)
	Px.outline(im, P.INK)
	_clear_hoist(im)
	_flag_fam[key] = im
	return im

## Column 0 stays empty: the flag is drawn with it over the pole, so the cloth sits right against the wood.
static func _clear_hoist(im: Image) -> void:
	for y in im.get_height():
		im.set_pixel(0, y, Color(0, 0, 0, 0))

# --- Workshop helpers ------------------------------------------------------------------------------------

## The bare flag pole (wood, lit left column, brass knob). Draw it before the roof so the roof hides its foot.
static func _pole(im: Image, o: Vector2i, kind: String, foot_y: int) -> void:
	var t: Vector2i = o + FLAG_POLE[kind]
	var l := B._lay(im)
	Px.rect(l, t.x - 1, t.y, 1, foot_y - t.y, P.WOOD[3])
	Px.rect(l, t.x, t.y, 1, foot_y - t.y, P.WOOD[1])
	Px.rect(l, t.x - 1, t.y - 2, 2, 2, P.BRASS[3])
	Px.put(l, t.x, t.y - 1, P.BRASS[1])
	B._stamp(im, l)

## Brick smokestack (x, y = top-left of the shaft, below the cap): lit left column, darker right strip,
## iron bands every 18 px, a corbelled cap.
static func _stack(im: Image, x: int, y: int, w: int, h: int, seed: int) -> void:
	var sk := B._lay(im)
	B._masonry(sk, x, y, w, h, Px.rng(seed, 240), 4, P.ROOF)
	var dw := maxi(2, w / 4)
	B._masonry(sk, x + w - dw, y, dw, h, Px.rng(seed, 241), 4, _brick_dark())
	Px.rect(sk, x, y, 1, h, P.ROOF[3])
	for by in range(y + 10, y + h - 8, 18):
		Px.rect(sk, x, by, w, 2, P.METAL[1])
		Px.rect(sk, x, by, w, 1, P.METAL[2])
	B._stamp(im, sk)
	var cap := B._lay(im)
	B._box(cap, x - 2, y - 4, w + 4, 5, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	Px.rect(cap, x, y - 4, w, 1, P.INK_SOFT)
	B._stamp(im, cap)

## Corrugated iron roof: ridge xl..xr at yt over the eave el..er at yb (a trapezoid), ribs fanning out,
## lit left edge, dark eave band.
static func _iron_roof(im: Image, xl: int, xr: int, yt: int, el: int, er: int, yb: int) -> void:
	var rf := B._lay(im)
	Px.poly(rf, B._pv([xl, yt, xr, yt, er, yb, el, yb]), P.METAL[2])
	var n := maxi(2, (er - el) / 4)
	for i in range(1, n):
		var f := float(i) / n
		var xt := roundi(xl + (xr - xl) * f)
		var xb := roundi(el + (er - el) * f)
		Px.line(rf, xt, yt + 1, xb, yb - 1, P.METAL[3] if f < 0.5 else P.METAL[1])
	Px.line(rf, xl, yt, el, yb, P.METAL[4])
	Px.line(rf, xr - 1, yt, er - 1, yb, P.METAL[1])
	Px.rect(rf, el, yb - 2, er - el, 2, P.METAL[1])
	Px.rect(rf, xl, yt, xr - xl, 1, P.METAL[4])
	B._stamp(im, rf)

## Slate roof (any polygon), courses of dark stone shingles.
static func _slate(im: Image, pts: PackedVector2Array, seed: int) -> void:
	var rf := B._lay(im)
	B._shingles(rf, pts, _stone_dark(), 3, 4, 6, seed)
	B._stamp(im, rf)

## Brick (or any masonry ramp) clipped to a polygon, into `lay`.
static func _brick_poly(lay: Image, pts: PackedVector2Array, r: RandomNumberGenerator, ramp: Array) -> void:
	var m := B._lay(lay)
	Px.poly(m, pts, ramp[2])
	var u := m.get_used_rect()
	var br := B._lay(lay)
	B._masonry(br, u.position.x, u.position.y, u.size.x, u.size.y, r, 4, ramp)
	lay.blit_rect_mask(br, m, Rect2i(Vector2i.ZERO, lay.get_size()), Vector2i.ZERO)

## Round-headed opening: stone rim with a keystone, filled with `fill`. (x, y) = top-left of the opening.
static func _arch(im: Image, x: int, y: int, w: int, h: int, fill: Color) -> void:
	var rr := w / 2.0
	var cx := x + rr - 0.5
	var sp := y + int(rr)
	Px.ellipse(im, cx, y + rr, rr + 2.0, rr + 2.0, P.STONE[3])
	Px.rect(im, x - 2, sp, w + 4, h - int(rr), P.STONE[2])
	Px.rect(im, x - 2, sp, 1, h - int(rr), P.STONE[3])
	Px.ellipse(im, cx, y + rr, rr, rr, fill)
	Px.rect(im, x, sp, w, h - int(rr), fill)
	Px.rect(im, roundi(cx) - 1, y - 2, 2, 2, P.STONE[4])

## Arched window with warm glass and a mullion (x, y = top-left of the glass).
static func _arch_window(im: Image, x: int, y: int, w: int, h: int) -> void:
	var rr := w / 2.0
	var cx := x + rr - 0.5
	Px.ellipse(im, cx, y + rr, rr + 1.0, rr + 1.0, P.INK_SOFT)
	Px.rect(im, x - 1, y + int(rr), w + 2, h - int(rr) + 1, P.INK_SOFT)
	Px.ellipse(im, cx, y + rr, rr, rr, P.FIRE[3])
	Px.rect(im, x, y + int(rr), w, h - int(rr), P.FIRE[3])
	Px.rect(im, x + w / 2, y + 1, w - w / 2, h - 1, P.FIRE[2])
	Px.put(im, x + 1, y + int(rr), P.FIRE[4])
	Px.rect(im, x + w / 2 - 1, y, 1, h, P.WOOD[1])
	Px.rect(im, x - 2, y + h, w + 4, 2, P.STONE[3])
	Px.rect(im, x - 2, y + h + 1, w + 4, 1, P.STONE[1])

## Iron-gridded factory window with warm panes (machine shop style).
static func _grid_window(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 2, P.INK_SOFT)
	Px.rect(im, x, y, w, h, P.FIRE[3])
	Px.rect(im, x + w / 2, y, w - w / 2, h, P.FIRE[2])
	Px.put(im, x + 1, y + 1, P.FIRE[4])
	for gx in range(x + 3, x + w - 1, 4):
		Px.rect(im, gx, y, 1, h, P.METAL[1])
	Px.rect(im, x, y + h / 2, w, 1, P.METAL[1])
	Px.rect(im, x - 2, y + h + 1, w + 4, 2, P.STONE[3])
	Px.rect(im, x - 2, y + h + 2, w + 4, 1, P.STONE[2])

## Upright drum (fuel, oil): painted body (ramp 1..3), ribs, lit left, lid ellipse.
static func _drum(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x, y + 1, w, h - 1, ramp[2])
	Px.rect(im, x, y + 1, 2, h - 1, ramp[3])
	Px.rect(im, x + w - 2, y + 1, 2, h - 1, ramp[1])
	for ry in [y + h / 3, y + 2 * h / 3]:
		Px.rect(im, x, ry, w, 1, ramp[1])
	Px.ellipse(im, x + w / 2.0 - 0.5, y + 1.0, w / 2.0, 1.6, ramp[3])
	Px.put(im, x + w - 3, y + 1, P.INK_SOFT)

## Sawtooth roof of n teeth (tw px wide each) from x0, eave ye, tooth height th, depth dp; glazed north light
## along each ridge; plank gable fronts with a band down to ye + 10 (the caller draws the wall below that).
static func _sawtooth(im: Image, x0: int, n: int, tw: int, ye: int, th: int, dp: int, r: RandomNumberGenerator) -> void:
	for k in range(n - 1, -1, -1):
		var xa: int = x0 + tw * k
		var xb: int = xa + tw
		var rf := B._lay(im)
		Px.poly(rf, B._pv([xa, ye, xb, ye - th, xb, ye - th - dp, xa, ye - dp]), P.METAL[2])
		for j in range(0, dp, 4):
			Px.line(rf, xa, ye - j, xb, ye - th - j, P.METAL[1])
			if j % 8 == 4:
				Px.line(rf, xa, ye - j - 1, xb, ye - th - j - 1, P.METAL[3])
		Px.line(rf, xa, ye - dp, xb, ye - th - dp, P.METAL[4])
		Px.rect(rf, xb - 2, ye - th - dp, 2, dp, P.METAL[1])
		B._stamp(im, rf)
		var sl := B._lay(im)
		var q := PackedVector2Array()
		for uv: Vector2 in [Vector2(0.6, 0.12), Vector2(0.88, 0.12), Vector2(0.88, 0.88), Vector2(0.6, 0.88)]:
			q.append(Vector2(xa + tw * uv.x, ye - th * uv.x - dp * uv.y))
		Px.poly(sl, q, P.ICE[1])
		Px.poly(sl, PackedVector2Array([q[0], q[0] + Vector2(2, -0.5), q[3] + Vector2(2, -0.5), q[3]]), P.ICE[2])
		for vb in [0.35, 0.65]:
			var p0 := Vector2(xa + tw * 0.6, ye - th * 0.6 - dp * vb)
			var p1 := Vector2(xa + tw * 0.88, ye - th * 0.88 - dp * vb)
			Px.line(sl, roundi(p0.x), roundi(p0.y), roundi(p1.x), roundi(p1.y), P.METAL[1])
		B._stamp(im, sl)
	var face := B._lay(im)
	for k in n:
		var xa: int = x0 + tw * k
		Px.poly(face, B._pv([xa + 2, ye + 1, xa + tw, ye - th + 1, xa + tw, ye + 1]), P.WOOD[2])
	Px.rect(face, x0 + 2, ye, tw * n - 4, 10, P.WOOD[2])
	var boards := B._lay(im)
	B._vboards(boards, x0 + 2, ye - th - 1, tw * n - 4, th + 11, P.WOOD, 2, 5, r)
	var wall := B._lay(im)
	wall.blit_rect_mask(boards, face, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	Px.rect(wall, x0 + 2, ye + 8, tw * n - 4, 2, P.WOOD[1])
	B._stamp(im, wall)

# --- Smithy (2x2) ----------------------------------------------------------------------------------------

## Smithy: stone forge house under slate, timber wall plate, an arched forge mouth with the hearth glowing
## and leather bellows inside, a brick chimney through the roof, an anvil on a stump and a weapon rack
## (spears, a sword) by the right wall. Returns [image, emissive layer].
static func _smithy(seed: int) -> Array:
	var r := Px.rng(seed, 250)
	var im := B._canvas(2, 2, B.R2)          # 72 x 98, footprint rows 33..96, origin (36, 96)
	var o := B._origin(2, 2, B.R2)
	var em := B._lay(im)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	_pole(im, o, "smithy", 50)               # pole top (10, 14)
	_slate(im, B._pv([16, 38, 48, 38, 64, 61, 2, 61]), seed + 251)
	var rc := B._lay(im)
	Px.rect(rc, 15, 36, 34, 3, P.STONE[2])
	Px.rect(rc, 15, 36, 34, 1, P.STONE[4])
	B._stamp(im, rc)
	_stack(im, 44, 14, 10, 34, seed + 252)  # shaft y 14..47, cap y 10..14
	# stone walls, timber wall plate and corner posts, footing
	var wall := B._lay(im)
	B._masonry(wall, 5, 61, 56, 30, r, 5, P.STONE)
	Px.rect(wall, 4, 60, 58, 3, P.WOOD[2])
	Px.rect(wall, 4, 60, 58, 1, P.WOOD[3])
	Px.rect(wall, 4, 62, 58, 1, P.WOOD[1])
	B._post(wall, 5, 63, 3, 27, P.WOOD)
	B._post(wall, 58, 63, 3, 27, P.WOOD)
	B._stone_course(wall, 4, 90, 58, 6, r)
	_arch(wall, 12, 67, 22, 23, P.INK_SOFT)  # forge mouth
	B._window(wall, 43, 69, 8, 7)
	B._stamp(im, wall)
	# fire light on the back of the forge (no outline: it is light, not a part)
	var spill := B._lay(im)
	for p in [[15, 76, 17], [14, 74, 19], [16, 72, 15], [19, 70, 9]]:
		Px.rect(spill, p[0], p[1], p[2], 1, P.FIRE[1])
	im.blend_rect(spill, full, Vector2i.ZERO)
	em.blend_rect(spill, full, Vector2i.ZERO)
	# hearth: brick block with glowing coals on top
	var hf := B._lay(im)
	B._masonry(hf, 16, 81, 15, 9, Px.rng(seed, 253), 3, P.ROOF)
	Px.rect(hf, 16, 81, 15, 1, P.ROOF[3])
	var gl := B._lay(im)
	Px.rect(gl, 17, 78, 13, 3, P.FIRE[2])
	Px.rect(gl, 19, 78, 9, 2, P.FIRE[3])
	Px.rect(gl, 21, 78, 5, 1, P.FIRE[4])
	for p in [Vector2i(18, 77), Vector2i(24, 76), Vector2i(27, 77), Vector2i(22, 75)]:
		Px.put(gl, p.x, p.y, P.FIRE[3] if p.y > 75 else P.FIRE[4])
	hf.blend_rect(gl, full, Vector2i.ZERO)
	em.blend_rect(gl, full, Vector2i.ZERO)
	B._stamp(im, hf)
	# leather bellows (left, inside the mouth) blowing into the hearth
	var bl := B._lay(im)
	Px.poly(bl, B._pv([12, 72, 16, 75, 16, 80, 12, 79]), P.LEATHER[2])
	Px.line(bl, 12, 72, 16, 75, P.LEATHER[3])
	Px.rect(bl, 16, 78, 2, 1, P.METAL[2])
	B._stamp(im, bl)
	# anvil on a stump (front right)
	var st := B._lay(im)
	B._post(st, 41, 87, 9, 9, P.WOOD)
	Px.rect(st, 41, 87, 9, 1, P.WOOD[4])
	B._stamp(im, st)
	var av := B._lay(im)
	Px.rect(av, 43, 84, 6, 3, P.METAL[1])
	Px.rect(av, 40, 81, 12, 3, P.METAL[2])
	Px.rect(av, 40, 81, 12, 1, P.METAL[4])
	Px.poly(av, B._pv([40, 81, 35, 82, 40, 84]), P.METAL[2])
	Px.rect(av, 41, 86, 10, 1, P.METAL[1])
	B._stamp(im, av)
	# weapon rack (right wall): two posts, rails, spears and a sword
	var rk := B._lay(im)
	B._post(rk, 61, 70, 2, 26, P.WOOD)
	B._post(rk, 68, 70, 2, 26, P.WOOD)
	for ry in [73, 86]:
		Px.rect(rk, 60, ry, 11, 2, P.WOOD[2])
		Px.rect(rk, 60, ry, 11, 1, P.WOOD[3])
	B._stamp(im, rk)
	var wp := B._lay(im)
	for sx in [63, 66]:
		Px.rect(wp, sx, 66, 1, 29, P.WOOD[3])
		Px.poly(wp, B._pv([sx, 61, sx + 1, 64, sx, 66, sx - 1, 64]), P.METAL[3])
	Px.rect(wp, 65, 76, 1, 9, P.METAL[3])
	Px.rect(wp, 64, 85, 3, 1, P.BRASS[2])
	Px.rect(wp, 65, 86, 1, 3, P.LEATHER[2])
	B._stamp(im, wp)
	return [im, em]

# --- Powder mill (2x2) -----------------------------------------------------------------------------------

## Powder mill: a tall stone mill under a steep wood-shingle roof, a red warning diamond over a strapped door,
## a waterwheel turning in a stone race on the right, red-banded powder kegs and saltpeter sacks.
static func _powder_mill(seed: int) -> Image:
	var r := Px.rng(seed, 260)
	var im := B._canvas(2, 2, B.R2)          # 72 x 98, footprint rows 33..96, origin (36, 96)
	var o := B._origin(2, 2, B.R2)
	_pole(im, o, "powder_mill", 48)          # pole top (9, 8)
	var rf := B._lay(im)
	B._shingles(rf, B._pv([26, 24, 50, 65, 2, 65]), P.WOOD, 2, 4, 5, seed + 261)
	B._stamp(im, rf)
	var bb := B._lay(im)
	B._beam(bb, 26, 23, 3, 64, P.WOOD)
	B._beam(bb, 26, 23, 49, 64, P.WOOD)
	Px.rect(bb, 24, 21, 4, 3, P.WOOD[3])
	B._stamp(im, bb)
	# stone ground floor + footing
	var wall := B._lay(im)
	B._masonry(wall, 5, 65, 42, 26, r, 5, P.STONE)
	Px.rect(wall, 5, 65, 42, 2, P.STONE[1])
	B._stone_course(wall, 4, 90, 44, 6, r)
	# strapped plank door
	Px.rect(wall, 18, 73, 13, 18, P.WOOD[0])
	B._vboards(wall, 19, 74, 11, 17, P.PLANK, 1, 4, r)
	for sy in [77, 86]:
		Px.rect(wall, 19, sy, 11, 2, P.METAL[1])
		Px.rect(wall, 19, sy, 11, 1, P.METAL[2])
	Px.rect(wall, 27, 81, 2, 2, P.BRASS[3])
	Px.rect(wall, 9, 71, 5, 7, P.INK_SOFT)
	Px.rect(wall, 10, 72, 3, 5, P.ICE[1])
	Px.put(wall, 10, 72, P.ICE[3])
	B._stamp(im, wall)
	# red warning diamond (white rim, ink bang) over the door
	var wd := B._lay(im)
	Px.poly(wd, B._pv([24.5, 64, 29.5, 69, 24.5, 74, 19.5, 69]), P.WHITE)
	Px.poly(wd, B._pv([24.5, 65.5, 28, 69, 24.5, 72.5, 21, 69]), P.CLOTH_RED[2])
	Px.put(wd, 24, 67, P.CLOTH_RED[3])
	Px.rect(wd, 24, 67, 1, 3, P.INK)
	Px.put(wd, 24, 71, P.INK)
	B._stamp(im, wd)
	# stone race with water (right)
	var rc := B._lay(im)
	B._masonry(rc, 44, 88, 26, 8, Px.rng(seed, 262), 4, P.STONE)
	Px.rect(rc, 46, 88, 22, 3, P.WATER[2])
	Px.rect(rc, 46, 88, 22, 1, P.WATER[3])
	for fx in [49, 55, 62]:
		Px.rect(rc, fx, 89, 2, 1, P.FOAM)
	B._stamp(im, rc)
	# waterwheel: rim ring, 8 spokes, 12 paddles, iron hub
	var wh := B._lay(im)
	var c := Vector2(57.0, 75.0)
	for y in range(61, 90):
		for x in range(43, 72):
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c + Vector2(0.5, 0.5))
			if d <= 12.5 and d > 10.3:
				Px.put(wh, x, y, P.WOOD[3] if x + y < c.x + c.y else P.WOOD[2])
	for i in 8:
		var a := TAU * i / 8.0 + 0.2
		var e := c + Vector2(cos(a), sin(a)) * 10.5
		Px.line(wh, roundi(c.x), roundi(c.y), roundi(e.x), roundi(e.y), P.WOOD[2])
	B._stamp(im, wh)
	var pd := B._lay(im)
	for i in 12:
		var a := TAU * i / 12.0
		var e := c + Vector2(cos(a), sin(a)) * 13.0
		Px.rect(pd, roundi(e.x) - 1, roundi(e.y) - 1, 3, 3, P.PLANK[2] if e.y < c.y else P.PLANK[1])
	B._stamp(im, pd)
	var hb := B._lay(im)
	Px.shaded_ellipse(hb, c.x, c.y, 3.0, 3.0, P.METAL, 1, 3)
	Px.put(hb, roundi(c.x), roundi(c.y), P.INK_SOFT)
	B._stamp(im, hb)
	# powder kegs with red bands (front middle)
	for kx in [32, 39]:
		var kg := B._lay(im)
		B._barrel(kg, kx, 83, 7, 13)
		Px.rect(kg, kx, 88, 7, 2, P.CLOTH_RED[2])
		Px.rect(kg, kx + 1, 88, 2, 1, P.CLOTH_RED[3])
		B._stamp(im, kg)
	# saltpeter sacks (left of the door)
	var sk := B._lay(im)
	B._sack(sk, 11.0, 96.0, 8.0, 10.0)
	B._stamp(im, sk)
	var sk2 := B._lay(im)
	B._sack(sk2, 16.5, 96.0, 7.0, 8.0, 0)
	B._stamp(im, sk2)
	return im

# --- Arsenal (3x3) ---------------------------------------------------------------------------------------

## Arsenal: a symmetric brick armoury with stone quoins and cornice under an iron hip roof, a stone pediment
## with a brass star, two arched plank doors, barred windows, a rack of muskets on the left wall and a field
## cannon on its carriage at the right front.
static func _arsenal(seed: int) -> Image:
	var r := Px.rng(seed, 270)
	var im := B._canvas(3, 3, B.R3)          # 104 x 141, footprint rows 44..139, origin (52, 139)
	var o := B._origin(3, 3, B.R3)
	_pole(im, o, "arsenal", 70)              # pole top (14, 14)
	_iron_roof(im, 24, 80, 50, 3, 101, 86)
	# brick walls, stone quoins, footing
	var wall := B._lay(im)
	B._masonry(wall, 6, 90, 92, 43, r, 4, P.ROOF)
	for qy in range(90, 133, 6):
		var qw := 6 if ((qy - 90) / 6) % 2 == 0 else 9
		for qx in [6, 98 - qw]:
			Px.rect(wall, qx, qy, qw, 5, P.STONE[3])
			Px.rect(wall, qx, qy + 4, qw, 1, P.STONE[1])
			Px.rect(wall, qx, qy, qw, 1, P.STONE[4])
	B._stone_course(wall, 5, 133, 94, 6, r)
	# arched plank doors with iron straps
	for dx in [30, 56]:
		_arch(wall, dx, 101, 18, 32, P.WOOD[0])
		B._vboards(wall, dx + 1, 111, 7, 22, P.PLANK, 1, 3, r)
		B._vboards(wall, dx + 10, 111, 7, 22, P.PLANK, 1, 3, r)
		for sy in [115, 126]:
			Px.rect(wall, dx, sy, 18, 2, P.METAL[1])
			Px.rect(wall, dx, sy, 18, 1, P.METAL[2])
		Px.rect(wall, dx + 6, 120, 2, 2, P.BRASS[3])
		Px.rect(wall, dx + 10, 120, 2, 2, P.BRASS[3])
	# barred windows
	for wx in [13, 81]:
		Px.rect(wall, wx - 1, 99, 12, 13, P.STONE[3])
		Px.rect(wall, wx, 100, 10, 11, P.INK_SOFT)
		Px.rect(wall, wx, 100, 10, 3, P.FIRE[1])
		for bx in range(wx + 1, wx + 10, 3):
			Px.rect(wall, bx, 100, 1, 11, P.METAL[3])
		Px.rect(wall, wx - 2, 111, 14, 2, P.STONE[3])
		Px.rect(wall, wx - 2, 112, 14, 1, P.STONE[1])
	B._stamp(im, wall)
	# stone cornice + pediment with a brass star
	var cn := B._lay(im)
	B._box(cn, 4, 86, 96, 4, P.STONE[4], P.STONE[3], P.STONE[1])
	B._stamp(im, cn)
	var pe := B._lay(im)
	Px.poly(pe, B._pv([32, 88, 52, 70, 72, 88]), P.STONE[3])
	Px.poly(pe, B._pv([37, 86, 52, 73, 67, 86]), P.STONE[2])
	Px.line(pe, 32, 87, 52, 69, P.STONE[4])
	B._stamp(im, pe)
	var em := B._lay(im)
	Px.shaded_ellipse(em, 52.0, 81.0, 4.0, 4.0, P.BRASS, 1, 4)
	for a in 5:
		var ang := TAU * a / 5.0 - PI / 2.0
		Px.put(em, roundi(52 + cos(ang) * 2.0), roundi(81 + sin(ang) * 2.0), P.BRASS[0])
	B._stamp(im, em)
	# musket rack on the left wall
	var mr := B._lay(im)
	Px.rect(mr, 9, 121, 19, 2, P.WOOD[2])
	Px.rect(mr, 9, 121, 19, 1, P.WOOD[3])
	Px.rect(mr, 9, 131, 19, 2, P.WOOD[1])
	B._stamp(im, mr)
	var mk := B._lay(im)
	for mx in [11, 15, 19, 23]:
		Px.rect(mk, mx, 114, 1, 11, P.METAL[3])
		Px.rect(mk, mx, 125, 2, 7, P.WOOD[2])
		Px.put(mk, mx, 125, P.WOOD[3])
		Px.put(mk, mx, 113, P.METAL[4])
	B._stamp(im, mk)
	# field cannon (right front): barrel on a carriage, spoked wheel in front
	var tr := B._lay(im)
	B._beam(tr, 80, 136, 92, 128, P.WOOD)
	B._stamp(im, tr)
	var cb := B._lay(im)
	Px.poly(cb, B._pv([78, 126, 100, 118, 101, 122, 80, 131]), P.METAL[1])
	Px.line(cb, 79, 126, 100, 119, P.METAL[3])
	Px.rect(cb, 99, 118, 2, 5, P.METAL[2])
	Px.ellipse(cb, 79.0, 128.5, 2.5, 3.0, P.METAL[1])
	B._stamp(im, cb)
	var wl := B._lay(im)
	Px.ellipse(wl, 88.0, 132.0, 6.5, 6.5, P.WOOD[2])
	for i in 6:
		var a := TAU * i / 6.0
		Px.line(wl, 88, 132, roundi(88 + cos(a) * 5.0), roundi(132 + sin(a) * 5.0), P.WOOD[1])
	Px.shaded_ellipse(wl, 88.0, 132.0, 1.8, 1.8, P.METAL, 1, 3)
	B._stamp(im, wl)
	# cannon balls
	for bp in [[96.0, 136.5], [100.0, 136.5], [98.0, 133.5]]:
		var cbl := B._lay(im)
		Px.shaded_ellipse(cbl, bp[0], bp[1], 1.8, 1.8, P.METAL, 0, 2)
		B._stamp(im, cbl)
	return im

# --- Steel mill (3x3) ------------------------------------------------------------------------------------

## Steel mill (modern): a pale ribbed melt shop under a flat red-trimmed roof with a glazed clerestory, its big
## bay open on a glowing pour under a yellow crane girder; beside it a white blast furnace banded in red, with
## a crown of uptake pipes, a downcomer to the dust catcher and a cast house whose tap hole runs into a ladle;
## two tall red-and-white stacks behind and steel coils on the apron. Returns [image, emissive].
static func _steel_mill(seed: int) -> Array:
	var rise: int = WORKSHOP_SPEC["steel_mill"][2]
	var im := B._canvas(3, 3, rise)          # 104 x 153, origin (52, 151)
	var o := B._origin(3, 3, rise)
	var em := B._lay(im)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	# twin stacks behind the melt shop, flag pole at the back left
	_band_stack(im, 28, 10, 8, 56)
	_band_stack(im, 40, 18, 8, 48)
	_pole_steel(im, o, "steel_mill", 64)     # pole top (12, 24)
	# blast furnace crown: two uptakes, header, bleeder; downcomer to the dust catcher on the right
	var cr := B._lay(im)
	_cyl(cr, 73, 18, 3, 18, P.METAL)
	_cyl(cr, 85, 18, 3, 18, P.METAL)
	B._box(cr, 71, 15, 19, 5, P.METAL[4], P.METAL[3], P.METAL[2])
	_cyl(cr, 79, 8, 3, 7, P.METAL)
	B._box(cr, 78, 6, 5, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.line(cr, 89, 17, 95, 25, P.METAL[3], 3)
	_cyl(cr, 94, 25, 4, 66, P.METAL)
	B._stamp(im, cr)
	# furnace shell: steel throat, tapered white shell with red bands, two walkway rings
	var fs := B._lay(im)
	_taper(fs, 80.0, 32, 42, 6.0, 7.0, P.METAL)
	_taper(fs, 80.0, 42, 112, 9.0, 12.5, _conc(), [[50, 54], [74, 78]], P.ROOF)
	for ring: Array in [[60, 14], [94, 15]]:
		var ry: int = ring[0]
		var hw: int = ring[1]
		Px.rect(fs, 80 - hw, ry - 3, hw * 2, 1, P.METAL[2])
		for px in range(80 - hw, 80 + hw, 3):
			Px.rect(fs, px, ry - 3, 1, 3, P.METAL[2])
		Px.rect(fs, 80 - hw, ry, hw * 2, 1, P.METAL[4])
		Px.rect(fs, 80 - hw, ry + 1, hw * 2, 1, P.METAL[2])
	B._stamp(im, fs)
	# dust catcher: white drum with a domed top and a cone hopper
	var dc := B._lay(im)
	_cyl(dc, 89, 88, 11, 16, _conc())
	Px.ellipse(dc, 94.5, 88.0, 5.5, 2.2, P.WOOL[3])
	Px.poly(dc, B._pv([89, 104, 100, 104, 96, 111, 93, 111]), P.GRAVEL[3])
	Px.rect(dc, 89, 92, 11, 2, P.ROOF[2])
	B._stamp(im, dc)
	# melt shop: flat roof (red fascia), clerestory monitor, rooftop plant
	var rf := B._lay(im)
	_roof_flat(rf, 5, 62, 58, 26, P.ROOF)
	B._stamp(im, rf)
	var mo := B._lay(im)
	B._box(mo, 11, 63, 46, 6, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	_glass(mo, 12, 70, 44, 4, 6, 0.35, seed + 7)
	B._stamp(im, mo)
	_hvac(im, 14, 77, 11, 6)
	_hvac(im, 42, 77, 11, 6)
	# melt shop wall: pale cladding, glass band, open bay with the pour
	var wl := B._lay(im)
	_clad(wl, 6, 88, 56, 54)
	_glass(wl, 9, 92, 50, 5, 5, 0.45, seed + 3)
	Px.rect(wl, 21, 104, 24, 4, P.METAL[2])
	Px.rect(wl, 21, 104, 24, 1, P.METAL[4])
	Px.rect(wl, 21, 105, 24, 1, P.METAL[3])
	Px.rect(wl, 22, 108, 22, 34, P.METAL[1])
	Px.rect(wl, 24, 110, 18, 32, P.INK)
	Px.rect(wl, 24, 111, 18, 2, P.BRASS[3])            # crane girder
	Px.rect(wl, 24, 113, 18, 1, P.INK_SOFT)
	Px.rect(wl, 30, 113, 1, 3, P.METAL[2])             # hook cables
	Px.rect(wl, 36, 113, 1, 3, P.METAL[2])
	Px.poly(wl, B._pv([27, 116, 38, 116, 37, 123, 29, 124]), P.METAL[1])   # tilted ladle
	Px.rect(wl, 27, 116, 11, 1, P.METAL[2])
	var pour := B._lay(im)
	Px.ellipse(pour, 33.0, 137.0, 8.5, 4.5, P.FIRE[1])
	Px.ellipse(pour, 33.0, 137.5, 6.0, 3.0, P.FIRE[2])
	Px.rect(pour, 34, 117, 4, 1, P.FIRE[3])            # molten lip
	Px.rect(pour, 33, 118, 2, 18, P.FIRE[3])           # stream
	Px.rect(pour, 33, 118, 1, 18, P.FIRE[4])
	Px.ellipse(pour, 33.5, 137.5, 3.5, 1.6, P.FIRE[3])
	Px.rect(pour, 32, 137, 3, 1, P.FIRE[4])
	for sp: Array in [[28, 131], [39, 130], [26, 135], [41, 134], [30, 128], [37, 127]]:
		Px.put(pour, sp[0], sp[1], P.FIRE[4])
	wl.blend_rect(pour, full, Vector2i.ZERO)
	em.blend_rect(pour, full, Vector2i.ZERO)
	_hazard(wl, 19, 134, 2, 7)
	_hazard(wl, 45, 134, 2, 7)
	B._stamp(im, wl)
	# cast house at the furnace foot: red-trimmed roof, pale wall, glowing tap hole
	var chr := B._lay(im)
	_roof_flat(chr, 62, 108, 38, 10, P.ROOF)
	B._stamp(im, chr)
	var ch := B._lay(im)
	_clad(ch, 63, 118, 36, 24)
	_glass(ch, 88, 122, 8, 4, 4, 0.5, seed + 9)
	Px.rect(ch, 69, 124, 17, 18, P.METAL[1])
	Px.rect(ch, 71, 126, 13, 16, P.INK)
	var tap := B._lay(im)
	Px.rect(tap, 72, 132, 11, 10, P.FIRE[1])
	Px.rect(tap, 73, 134, 9, 8, P.FIRE[2])
	Px.rect(tap, 75, 136, 5, 6, P.FIRE[3])
	Px.rect(tap, 76, 138, 3, 4, P.FIRE[4])
	Px.put(tap, 74, 130, P.FIRE[3])
	Px.put(tap, 80, 129, P.FIRE[4])
	ch.blend_rect(tap, full, Vector2i.ZERO)
	em.blend_rect(tap, full, Vector2i.ZERO)
	B._stamp(im, ch)
	# runner and ladle car on the apron in front of the tap
	var lc := B._lay(im)
	Px.rect(lc, 70, 146, 16, 3, P.METAL[1])
	Px.rect(lc, 70, 146, 16, 1, P.METAL[2])
	Px.ellipse(lc, 73.0, 149.0, 1.6, 1.6, P.INK_SOFT)
	Px.ellipse(lc, 83.0, 149.0, 1.6, 1.6, P.INK_SOFT)
	Px.poly(lc, B._pv([71, 140, 85, 140, 83, 147, 73, 147]), P.METAL[2])
	Px.rect(lc, 71, 140, 14, 1, P.METAL[3])
	var mol := B._lay(im)
	Px.rect(mol, 73, 141, 10, 2, P.FIRE[3])
	Px.rect(mol, 75, 141, 5, 1, P.FIRE[4])
	lc.blend_rect(mol, full, Vector2i.ZERO)
	em.blend_rect(mol, full, Vector2i.ZERO)
	B._stamp(im, lc)
	# steel coils on the apron (front left)
	for c: Array in [[10.0, 146.0], [18.0, 146.0], [14.0, 140.0]]:
		var cl := B._lay(im)
		Px.ellipse(cl, c[0], c[1], 3.6, 3.6, P.METAL[2])
		Px.ellipse(cl, c[0] - 0.5, c[1] - 0.5, 3.0, 3.0, P.METAL[3])
		Px.ellipse(cl, c[0] - 1.0, c[1] - 1.0, 1.6, 1.6, P.METAL[4])
		Px.ellipse(cl, c[0], c[1], 1.1, 1.1, P.METAL[1])
		B._stamp(im, cl)
	return [im, em]

# --- Refinery (3x3) --------------------------------------------------------------------------------------

## Refinery (modern): two white distillation columns with teal bands, walkway rings and ladders; a pale steel
## fired heater with a red-and-white stack and glowing peep holes; a slim flare stack burning at the back right;
## a white control room with lit glass where the flag flies; a pipe rack with teal and red product lines; up
## front two big white storage tanks (teal band, red band) and a sphere on legs. Returns [image, emissive].
static func _refinery(seed: int) -> Array:
	var rise: int = WORKSHOP_SPEC["refinery"][2]
	var im := B._canvas(3, 3, rise)          # 104 x 153, origin (52, 151)
	var o := B._origin(3, 3, rise)
	var em := B._lay(im)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	# flare stack (back right): slim steel mast with a platform, flame at the tip
	var fl := B._lay(im)
	_cyl(fl, 88, 16, 3, 86, P.METAL)
	B._box(fl, 86, 13, 7, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(fl, 85, 24, 9, 1, P.METAL[4])
	Px.rect(fl, 85, 25, 9, 1, P.METAL[2])
	_hazard(fl, 88, 40, 3, 4)
	B._stamp(im, fl)
	var fx := B._lay(im)
	Px.poly(fx, B._pv([89.5, 1, 93, 7, 92.5, 12, 86.5, 12, 86, 7]), P.FIRE[2])
	Px.poly(fx, B._pv([89.5, 4, 91.5, 8, 91, 12, 88, 12, 87.5, 8]), P.FIRE[3])
	Px.rect(fx, 89, 9, 2, 3, P.FIRE[4])
	B._stamp(im, fx)
	em.blend_rect(fx, full, Vector2i.ZERO)
	# distillation columns (back centre)
	_column(im, 36, 6, 11, 100, P.CLOTH_TEAL)
	_column(im, 52, 20, 8, 100, P.CLOTH_TEAL)
	# fired heater: stack, flat roof, pale cladding, peep holes
	_band_stack(im, 70, 28, 6, 32)
	var hr := B._lay(im)
	_roof_flat(hr, 59, 58, 26, 8, P.CLOTH_TEAL)
	B._stamp(im, hr)
	var ht := B._lay(im)
	_clad(ht, 60, 66, 24, 30)
	_bolt_sign(ht, 63, 70)
	var ph := B._lay(im)
	for i in 4:
		Px.rect(ht, 63 + i * 5, 83, 4, 4, P.METAL[1])
		Px.rect(ph, 64 + i * 5, 84, 2, 2, P.FIRE[3])
		Px.put(ph, 64 + i * 5, 84, P.FIRE[4])
	ht.blend_rect(ph, full, Vector2i.ZERO)
	em.blend_rect(ph, full, Vector2i.ZERO)
	B._stamp(im, ht)
	# control room (back left) under the flag
	_pole_steel(im, o, "refinery", 66)       # pole top (12, 26)
	var cr := B._lay(im)
	_roof_flat(cr, 4, 64, 26, 9, P.CLOTH_TEAL)
	B._stamp(im, cr)
	_hvac(im, 17, 65, 9, 5)
	var cw := B._lay(im)
	_wall(cw, 5, 73, 24, 22, 8)
	_glass(cw, 8, 77, 18, 6, 5, 0.6, seed + 5)
	B._stamp(im, cw)
	# pipe rack across the middle: steel, teal and red lines on steel bents
	var pr := B._lay(im)
	for bx in [30, 50, 74, 94]:
		Px.rect(pr, bx, 92, 2, 14, P.METAL[2])
		Px.rect(pr, bx, 92, 1, 14, P.METAL[3])
	_pipe_h(pr, 26, 90, 72)
	_pipe_h(pr, 26, 94, 72, P.CLOTH_TEAL)
	_pipe_h(pr, 26, 98, 72, P.CLOTH_RED)
	B._stamp(im, pr)
	# storage tanks up front + a sphere on legs
	_tank(im, 26.0, 112.0, 20.0, 22.0, _conc(), P.CLOTH_TEAL, 117.0, 4)
	var ld := B._lay(im)
	Px.line(ld, 12, 116, 20, 138, P.METAL[2])
	Px.line(ld, 14, 116, 22, 138, P.METAL[2])
	for k in range(0, 22, 3):
		Px.put(ld, 13 + int(k * 8.0 / 22.0), 116 + k, P.METAL[2])
	B._stamp(im, ld)
	_tank(im, 66.0, 118.0, 15.0, 18.0, _conc(), P.CLOTH_RED, 123.0, 4)
	var sl := B._lay(im)
	for lx in [86, 90, 94, 98]:
		Px.rect(sl, lx, 126, 2, 16, P.METAL[2])
		Px.rect(sl, lx, 126, 1, 16, P.METAL[3])
	Px.rect(sl, 85, 132, 15, 1, P.METAL[2])
	B._stamp(im, sl)
	var sp := B._lay(im)
	Px.ellipse(sp, 92.5, 123.0, 8.5, 8.5, P.GRAVEL[3])
	Px.ellipse(sp, 91.5, 122.0, 7.5, 7.5, P.WOOL[2])
	Px.ellipse(sp, 89.5, 120.0, 3.5, 3.0, P.WOOL[3])
	Px.rect(sp, 84, 124, 17, 1, P.CLOTH_TEAL[2])
	B._stamp(im, sp)
	return [im, em]

# --- Oil pump (2x2) ---------------------------------------------------------------------------------------

## Oil pump (modern pumpjack): an orange walking beam rocking on a pale steel A-frame over a concrete pad, the
## horse head hanging the bridle into a steel wellhead (red handwheel); pitman arms down to a dark counterweight
## on a teal gearbox with its motor and yellow belt guard; a flow line runs back to a white teal-banded tank.
## Not a workshop (no flag): build_workshops registers it as building/oil_pump (2x2, rise R2).
static func _oil_pump(_seed: int) -> Image:
	var im := B._canvas(2, 2, B.R2)          # 72 x 98, origin (36, 96)
	var pd := B._lay(im)
	B._rrect(pd, 3, 74, 62, 16, 2.0, P.GRAVEL[3])
	Px.rect(pd, 5, 74, 58, 1, P.WOOL[2])
	Px.rect(pd, 3, 86, 62, 3, P.GRAVEL[2])
	Px.rect(pd, 5, 89, 58, 1, P.GRAVEL[1])
	B._stamp(im, pd)
	_tank(im, 57.0, 28.0, 7.5, 22.0, _conc(), P.CLOTH_TEAL, 33.0, 3)
	var pp := B._lay(im)
	_cyl(pp, 58, 52, 3, 28, P.METAL)
	_pipe_h(pp, 11, 79, 50)
	B._stamp(im, pp)
	# A-frame (samson post) + bearing
	var af := B._lay(im)
	Px.line(af, 23, 85, 30, 45, P.METAL[3], 2)
	Px.line(af, 39, 85, 32, 45, P.METAL[2], 2)
	Px.rect(af, 26, 68, 10, 1, P.METAL[2])
	Px.rect(af, 21, 84, 5, 2, P.METAL[2])
	Px.rect(af, 37, 84, 5, 2, P.METAL[2])
	B._box(af, 28, 42, 7, 5, P.METAL[4], P.METAL[3], P.METAL[2])
	B._stamp(im, af)
	# pitman arms, gearbox, counterweight, motor + belt guard
	var pa := B._lay(im)
	Px.line(pa, 50, 39, 47, 58, P.METAL[2], 2)
	Px.rect(pa, 47, 37, 6, 2, P.METAL[3])
	B._stamp(im, pa)
	var gb := B._lay(im)
	B._box(gb, 39, 64, 15, 12, P.CLOTH_TEAL[3], P.CLOTH_TEAL[2], P.CLOTH_TEAL[1])
	Px.rect(gb, 39, 64, 15, 1, P.CLOTH_TEAL[3])
	Px.rect(gb, 37, 76, 19, 3, P.GRAVEL[2])
	Px.rect(gb, 37, 76, 19, 1, P.GRAVEL[3])
	B._stamp(im, gb)
	var cw := B._lay(im)
	Px.ellipse(cw, 47.0, 63.0, 7.0, 6.0, P.METAL[1])
	Px.ellipse(cw, 46.0, 62.0, 5.0, 4.0, P.METAL[2])
	Px.rect(cw, 41, 66, 13, 1, P.CLOTH_RED[2])
	Px.ellipse(cw, 47.0, 58.5, 1.4, 1.4, P.METAL[4])
	B._stamp(im, cw)
	var mt := B._lay(im)
	B._box(mt, 55, 71, 9, 8, P.METAL[4], P.METAL[3], P.METAL[2])
	for rx in range(57, 63, 2):
		Px.rect(mt, rx, 72, 1, 5, P.METAL[2])
	B._box(mt, 52, 66, 4, 11, P.BRASS[3], P.BRASS[3], P.CLOTH_CREAM[1])
	B._stamp(im, mt)
	# walking beam + horse head (orange)
	var bm := B._lay(im)
	Px.poly(bm, B._pv([10, 44, 52, 36, 52, 40, 10, 48]), P.ROOF[3])
	Px.line(bm, 10, 44, 52, 36, P.ROOF[4])
	Px.line(bm, 10, 48, 52, 40, P.ROOF[2])
	Px.poly(bm, B._pv([8, 41, 14, 41, 14, 57, 10, 59, 6, 56, 5, 48]), P.ROOF[3])
	Px.line(bm, 5, 48, 8, 41, P.ROOF[4])
	Px.line(bm, 5, 48, 6, 56, P.ROOF[4])
	Px.rect(bm, 13, 43, 1, 14, P.ROOF[2])
	Px.put(bm, 31, 42, P.INK_SOFT)
	B._stamp(im, bm)
	# bridle + polished rod into the wellhead (red handwheel)
	var br := B._lay(im)
	Px.rect(br, 6, 59, 1, 14, P.METAL[1])
	Px.rect(br, 9, 59, 1, 14, P.METAL[1])
	Px.rect(br, 5, 72, 6, 2, P.METAL[2])
	Px.rect(br, 7, 74, 2, 4, P.METAL[4])
	B._stamp(im, br)
	var wh := B._lay(im)
	B._box(wh, 5, 78, 6, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	B._box(wh, 4, 81, 8, 4, P.METAL[4], P.METAL[3], P.METAL[2])
	B._box(wh, 5, 85, 6, 3, P.METAL[3], P.METAL[2], P.METAL[1])
	Px.ellipse(wh, 13.5, 82.0, 2.2, 2.2, P.CLOTH_RED[2])
	Px.put(wh, 13, 81, P.CLOTH_RED[3])
	Px.put(wh, 13, 82, P.CLOTH_RED[1])
	B._stamp(im, wh)
	return im

# --- Engine works (3x3) ----------------------------------------------------------------------------------

## Engine works: a brick works under a 3-tooth sawtooth roof (24 px teeth), a tall stack behind on the right,
## plank double doors and arched windows, and in the yard an engine block (cylinder heads, flywheel) on a
## trestle under an A-frame hoist with its chain.
static func _engine_works(seed: int) -> Image:
	var r := Px.rng(seed, 300)
	var im := B._canvas(3, 3, B.R3)          # 104 x 141, footprint rows 44..139, origin (52, 139)
	var o := B._origin(3, 3, B.R3)
	_pole(im, o, "engine_works", 60)         # pole top (12, 18)
	_stack(im, 63, 16, 10, 70, seed + 301)   # cap y 12; base hidden behind the sawtooth roof, the yard stays clear for the hoist
	_sawtooth(im, 4, 3, 24, 94, 16, 32, r)
	var wall := B._lay(im)
	B._masonry(wall, 6, 104, 70, 29, r, 4, P.ROOF)
	Px.rect(wall, 6, 104, 70, 1, P.ROOF[3])
	B._post(wall, 6, 94, 3, 39, P.WOOD)
	B._post(wall, 73, 94, 3, 39, P.WOOD)
	B._stone_course(wall, 5, 133, 72, 6, r)
	_arch_window(wall, 13, 107, 9, 13)
	_arch_window(wall, 59, 107, 9, 13)
	Px.rect(wall, 29, 108, 24, 25, P.WOOD[0])
	for lx in [30, 42]:
		B._vboards(wall, lx, 110, 10, 23, P.PLANK, 1, 4, r)
		Px.rect(wall, lx, 110, 10, 1, P.PLANK[2])
		for sy in [114, 127]:
			Px.rect(wall, lx, sy, 10, 2, P.METAL[1])
			Px.rect(wall, lx, sy, 10, 1, P.METAL[2])
	Px.rect(wall, 40, 110, 2, 23, P.FIRE[2])
	B._stamp(im, wall)
	# A-frame hoist (yard, right)
	var af := B._lay(im)
	B._beam(af, 79, 138, 90, 96, P.WOOD)
	B._beam(af, 101, 138, 90, 96, P.WOOD)
	Px.rect(af, 86, 95, 9, 3, P.WOOD[2])
	Px.rect(af, 86, 95, 9, 1, P.WOOD[3])
	B._stamp(im, af)
	var ch := B._lay(im)
	for cy in range(98, 109, 2):
		Px.put(ch, 90, cy, P.METAL[3])
		Px.put(ch, 90 + (cy / 2) % 2, cy + 1, P.METAL[1])
	Px.rect(ch, 89, 109, 3, 2, P.METAL[2])
	B._stamp(im, ch)
	# trestle + engine block with three cylinder heads and a flywheel
	var ts := B._lay(im)
	Px.rect(ts, 79, 126, 22, 3, P.WOOD[2])
	Px.rect(ts, 79, 126, 22, 1, P.WOOD[3])
	for lg in [[81, 79], [97, 99]]:
		Px.line(ts, lg[0], 129, lg[1], 138, P.WOOD[1], 2)
	B._stamp(im, ts)
	var eb := B._lay(im)
	B._box(eb, 82, 115, 17, 11, P.METAL[3], P.METAL[1], P.METAL[0])
	Px.rect(eb, 83, 119, 15, 1, P.METAL[2])
	B._stamp(im, eb)
	for hx in [83, 89, 95]:
		var hd := B._lay(im)
		B._box(hd, hx, 111, 5, 4, P.METAL[4], P.METAL[2], P.METAL[1])
		B._stamp(im, hd)
	var fw := B._lay(im)
	Px.ellipse(fw, 80.0, 120.0, 3.0, 7.0, P.METAL[1])
	Px.ellipse(fw, 79.5, 119.5, 2.0, 5.5, P.METAL[2])
	Px.put(fw, 80, 120, P.INK_SOFT)
	B._stamp(im, fw)
	return im

# --- Arms factory (4x3) ----------------------------------------------------------------------------------

## Arms factory: a big brick factory under a 4-tooth sawtooth roof, three tall brick chimneys, a band of iron
## gridded windows, an iron roller loading door, and crates of rifles stacked at the right front (one open,
## rifles poking out).
static func _arms_factory(seed: int) -> Image:
	var r := Px.rng(seed, 310)
	var rise: int = WORKSHOP_SPEC["arms_factory"][2]
	var im := B._canvas(4, 3, rise)          # 136 x 145, footprint rows 48..143, origin (68, 143)
	var o := B._origin(4, 3, rise)
	_pole(im, o, "arms_factory", 64)         # pole top (12, 18)
	_stack(im, 41, 12, 9, 56, seed + 311)
	_stack(im, 73, 6, 10, 60, seed + 312)
	_stack(im, 105, 14, 9, 52, seed + 313)
	_sawtooth(im, 4, 4, 32, 98, 18, 32, r)
	var wall := B._lay(im)
	B._masonry(wall, 6, 108, 124, 29, r, 4, P.ROOF)
	Px.rect(wall, 6, 108, 124, 1, P.ROOF[3])
	for px in [6, 66, 127]:
		B._post(wall, px, 98, 3, 39, P.WOOD)
	B._stone_course(wall, 5, 137, 126, 6, r)
	for wx in [12, 30, 48, 88, 106]:
		_grid_window(wall, wx, 112, 13, 10)
	# iron roller loading door
	Px.rect(wall, 70, 113, 15, 24, P.INK_SOFT)
	for sy in range(114, 137, 2):
		Px.rect(wall, 71, sy, 13, 1, P.METAL[2] if (sy / 2) % 2 == 0 else P.METAL[3])
	Px.rect(wall, 70, 113, 15, 1, P.METAL[1])
	Px.rect(wall, 76, 133, 3, 2, P.BRASS[3])
	B._stamp(im, wall)
	# rifle crates (right front): two closed crates, an open one on top with rifles poking out
	var cr := B._lay(im)
	B._crate_box(cr, 99, 128, 17, 15, 4, r)
	B._stamp(im, cr)
	var cr2 := B._lay(im)
	B._crate_box(cr2, 116, 128, 17, 15, 4, r)
	B._stamp(im, cr2)
	var rf := B._lay(im)
	for rk in [[104, 109, 108, 124], [108, 107, 110, 124], [112, 108, 112, 124]]:
		Px.line(rf, rk[0], rk[1], rk[2], rk[3], P.METAL[3])
		Px.line(rf, rk[2], rk[3] - 5, rk[2], rk[3], P.WOOD[2], 2)
	B._stamp(im, rf)
	var oc := B._lay(im)
	Px.rect(oc, 102, 119, 15, 9, P.WOOD[2])
	Px.rect(oc, 102, 119, 15, 1, P.WOOD[3])
	Px.rect(oc, 102, 119, 2, 9, P.WOOD[1])
	Px.rect(oc, 115, 119, 2, 9, P.WOOD[1])
	Px.rect(oc, 102, 126, 15, 2, P.WOOD[1])
	Px.rect(oc, 107, 122, 6, 2, P.INK_SOFT)
	B._stamp(im, oc)
	var lid := B._lay(im)
	Px.line(lid, 118, 127, 124, 113, P.WOOD[3], 2)
	Px.line(lid, 120, 127, 126, 113, P.WOOD[2], 2)
	B._stamp(im, lid)
	return im

# --- Vehicle factory (4x4) -------------------------------------------------------------------------------

## Vehicle factory: the largest works. A tall brick shed under a corrugated barrel-vault roof with a louvred
## ventilator, a brick front gable with a fan lunette, a huge iron sliding door slid half open on its rail,
## and outside on the right a half-built hull (ribs showing) on blocks with loose wheels.
static func _vehicle_factory(seed: int) -> Image:
	var r := Px.rng(seed, 320)
	var rise: int = WORKSHOP_SPEC["vehicle_factory"][2]
	var im := B._canvas(4, 4, rise)          # 136 x 169, footprint rows 40..167, origin (68, 167)
	var o := B._origin(4, 4, rise)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	_pole(im, o, "vehicle_factory", 66)      # pole top (14, 30)
	var cx := 58.0
	# ventilator on the ridge
	var vt := B._lay(im)
	B._box(vt, 50, 34, 17, 12, P.METAL[3], P.METAL[2], P.METAL[1])
	for ly in range(37, 45, 2):
		Px.rect(vt, 52, ly, 13, 1, P.METAL[0])
	Px.rect(vt, 48, 31, 21, 3, P.METAL[2])
	Px.rect(vt, 48, 31, 21, 1, P.METAL[4])
	B._stamp(im, vt)
	# barrel vault: back arch (cy 84) swept forward to the front arch (cy 114), ribs as arcs
	var rf := B._lay(im)
	for y in range(44, 115):
		for x in range(4, 113):
			var inside := false
			for cy in [84.0, 114.0]:
				var ry := 40.0 if cy == 84.0 else 38.0
				var rx := 53.0 if cy == 84.0 else 55.0
				var dx := (x + 0.5 - cx) / rx
				if absf(dx) < 1.0 and y + 0.5 >= cy - ry * sqrt(1.0 - dx * dx) and y <= cy:
					inside = true
			if y >= 84 and x >= 5 and x <= 111:
				inside = true
			if inside:
				Px.put(rf, x, y, P.METAL[2])
	for j in range(0, 31, 3):
		var cyj := 84.0 + j
		var ryj := 40.0 - j / 15.0
		var rxj := 53.0 + j / 15.0
		for x in range(5, 112):
			var dx := (x + 0.5 - cx) / rxj
			if absf(dx) >= 1.0:
				continue
			var y := roundi(cyj - ryj * sqrt(1.0 - dx * dx))
			var col: Color = P.METAL[1] if j % 6 == 3 else (P.METAL[3] if x < cx else P.METAL[2])
			if j == 0:
				col = P.METAL[4] if x < cx else P.METAL[3]
			Px.put(rf, x, y, col)
	B._stamp(im, rf)
	# front gable: stone trim, brick lunette wall, fan window
	var gb := B._lay(im)
	Px.ellipse(gb, cx, 114.0, 56.0, 39.0, P.STONE[3])
	var gm := B._lay(im)
	Px.ellipse(gm, cx, 114.0, 53.0, 36.0, P.ROOF[2])
	var bk := B._lay(im)
	B._masonry(bk, 4, 76, 110, 40, Px.rng(seed, 321), 4, P.ROOF)
	gb.blit_rect_mask(bk, gm, full, Vector2i.ZERO)
	Px.ellipse(gb, cx, 114.0, 23.0, 19.0, P.STONE[3])
	Px.ellipse(gb, cx, 114.0, 21.0, 17.0, P.ICE[1])
	Px.ellipse(gb, cx - 3.0, 112.0, 14.0, 11.0, P.ICE[2])
	for i in 7:
		var a := PI + PI * (i + 1) / 8.0
		Px.line(gb, roundi(cx), 114, roundi(cx + cos(a) * 21.0), roundi(114.0 + sin(a) * 17.0), P.METAL[1])
	Px.ellipse(gb, cx, 114.0, 5.0, 4.0, P.METAL[1])
	var cut := B._lay(im)
	Px.rect(cut, 0, 114, im.get_width(), im.get_height() - 114, Color.WHITE)
	gb.blit_rect_mask(B._lay(im), cut, full, Vector2i.ZERO)
	B._stamp(im, gb)
	# front wall: brick, pilasters, footing, dark doorway
	var wall := B._lay(im)
	B._masonry(wall, 4, 114, 109, 47, r, 4, P.ROOF)
	Px.rect(wall, 4, 114, 109, 2, P.STONE[3])
	Px.rect(wall, 4, 115, 109, 1, P.STONE[1])
	B._post(wall, 4, 116, 6, 45, [P.ROOF[0], P.ROOF[1], P.ROOF[2], P.ROOF[3]])
	B._post(wall, 107, 116, 6, 45, [P.ROOF[0], P.ROOF[1], P.ROOF[2], P.ROOF[3]])
	B._stone_course(wall, 3, 161, 111, 6, r)
	Px.rect(wall, 22, 123, 72, 38, P.INK_SOFT)
	Px.rect(wall, 23, 124, 70, 37, P.METAL[0])
	# inside: a hull nose on stands in the dark
	Px.rect(wall, 28, 146, 30, 9, P.METAL[1])
	Px.rect(wall, 28, 146, 30, 1, P.METAL[2])
	Px.rect(wall, 30, 155, 3, 6, P.WOOD[1])
	Px.rect(wall, 52, 155, 3, 6, P.WOOD[1])
	B._stamp(im, wall)
	# door rail + sliding door leaf (half open, slid right)
	var rl := B._lay(im)
	Px.rect(rl, 18, 119, 82, 3, P.METAL[1])
	Px.rect(rl, 18, 119, 82, 1, P.METAL[3])
	B._stamp(im, rl)
	var dl := B._lay(im)
	Px.rect(dl, 58, 122, 40, 39, P.METAL[2])
	for sx in range(60, 97, 2):
		Px.rect(dl, sx, 123, 1, 37, P.METAL[3] if sx < 78 else P.METAL[1])
	Px.rect(dl, 58, 122, 2, 39, P.METAL[4])
	Px.rect(dl, 96, 122, 2, 39, P.METAL[1])
	Px.rect(dl, 58, 140, 40, 2, P.METAL[1])
	Px.line(dl, 60, 124, 96, 139, P.METAL[1])
	Px.line(dl, 60, 158, 96, 143, P.METAL[1])
	Px.rect(dl, 62, 139, 3, 4, P.BRASS[3])
	B._stamp(im, dl)
	for wx in [62, 92]:
		var wr := B._lay(im)
		Px.ellipse(wr, wx + 0.5, 121.0, 2.0, 2.0, P.METAL[1])
		B._stamp(im, wr)
	# half-built hull on blocks (right front): lower plates riveted, ribs standing above
	var hb := B._lay(im)
	for bx in [108, 126]:
		B._box(hb, bx, 160, 6, 5, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	B._stamp(im, hb)
	var hr := B._lay(im)
	for rx in [106, 112, 118, 124, 130]:
		Px.rect(hr, rx, 136, 2, 12, P.METAL[1])
		Px.put(hr, rx, 136, P.METAL[3])
	Px.rect(hr, 105, 136, 28, 2, P.METAL[2])
	Px.rect(hr, 105, 136, 28, 1, P.METAL[3])
	B._stamp(im, hr)
	var hl := B._lay(im)
	Px.poly(hl, B._pv([104, 146, 133, 146, 134, 152, 129, 160, 108, 160, 104, 153]), P.METAL[2])
	Px.rect(hl, 104, 146, 30, 2, P.METAL[3])
	Px.rect(hl, 106, 155, 24, 5, P.METAL[1])
	for rv in range(107, 132, 4):
		Px.put(hl, rv, 150, P.METAL[4])
	B._stamp(im, hl)
	# loose wheels leaning in front of the hull
	for wc in [Vector2(113.5, 161.0), Vector2(126.5, 161.5)]:
		var wl := B._lay(im)
		Px.ellipse(wl, wc.x, wc.y, 5.5, 5.5, P.INK_SOFT)
		Px.ellipse(wl, wc.x, wc.y, 3.5, 3.5, P.METAL[2])
		Px.ellipse(wl, wc.x - 0.5, wc.y - 0.5, 1.5, 1.5, P.METAL[4])
		Px.put(wl, roundi(wc.x) - 3, roundi(wc.y) - 4, P.METAL[2])
		B._stamp(im, wl)
	return im

# --- Depot (3x4, public only) ----------------------------------------------------------------------------

## Depot: a low brick garage under a flat gravel roof with a stone parapet, three roll-door bays (the middle
## one half raised), a concrete ramp, an office tower at the back left carrying the flag pole, and a red fuel
## pump with drums in the yard on the right.
static func _depot(seed: int) -> Image:
	var r := Px.rng(seed, 330)
	var rise: int = WORKSHOP_SPEC["vehicle_depot"][2]
	var im := B._canvas(3, 4, rise)          # 104 x 165, footprint rows 36..163, origin (52, 163)
	var o := B._origin(3, 4, rise)
	_pole(im, o, "vehicle_depot", 34)                # pole top (19, 10), on the tower roof
	# office tower: slate hip, brick shaft, lit windows
	_slate(im, B._pv([13, 29, 27, 29, 35, 41, 5, 41]), seed + 331)
	var tw := B._lay(im)
	B._masonry(tw, 7, 41, 26, 60, Px.rng(seed, 332), 4, P.ROOF)
	B._masonry(tw, 28, 41, 5, 60, Px.rng(seed, 333), 4, _brick_dark())
	Px.rect(tw, 7, 41, 26, 1, P.ROOF[0])
	Px.rect(tw, 7, 42, 1, 59, P.ROOF[3])
	B._window(tw, 12, 50, 6, 7)
	B._window(tw, 22, 50, 6, 7)
	B._window(tw, 12, 67, 6, 7)
	B._window(tw, 22, 67, 6, 7)
	B._stamp(im, tw)
	# flat gravel roof with parapets
	var rf := B._lay(im)
	Px.poly(rf, B._pv([8, 96, 80, 96, 82, 117, 5, 117]), P.GRAVEL[2])
	for y in range(97, 117):
		for x in range(6, 82):
			if rf.get_pixel(x, y).a > 0.5:
				var hv := Px.hash3(x, y, 91) % 11
				if hv == 0:
					Px.put(rf, x, y, P.GRAVEL[3])
				elif hv == 1:
					Px.put(rf, x, y, P.GRAVEL[1])
	Px.rect(rf, 8, 95, 72, 2, P.STONE[3])
	B._stamp(im, rf)
	var vb := B._lay(im)
	B._box(vb, 52, 101, 12, 7, P.METAL[3], P.METAL[2], P.METAL[1])
	Px.rect(vb, 54, 104, 8, 1, P.METAL[0])
	B._stamp(im, vb)
	var pa := B._lay(im)
	B._box(pa, 4, 116, 80, 6, P.STONE[4], P.STONE[3], P.STONE[1])
	B._stamp(im, pa)
	# front wall with three bays
	var wall := B._lay(im)
	B._masonry(wall, 5, 122, 78, 35, r, 4, P.ROOF)
	B._stone_course(wall, 4, 155, 80, 3, r)
	for i in 3:
		var bx := 10 + i * 24
		B._box(wall, bx - 2, 125, 22, 3, P.STONE[4], P.STONE[3], P.STONE[1])
		Px.rect(wall, bx, 128, 18, 29, P.INK_SOFT)
		var top := 157 if i != 1 else 142
		for sy in range(129, top, 2):
			Px.rect(wall, bx + 1, sy, 16, 1, P.METAL[2] if (sy / 2) % 2 == 0 else P.METAL[3])
		Px.rect(wall, bx + 1, top - 1, 16, 1, P.METAL[1])
		Px.rect(wall, bx + 8, top - 3, 2, 1, P.BRASS[3])
		if i == 1:
			Px.rect(wall, bx + 1, 142, 16, 15, P.METAL[0])
			_drum(wall, bx + 4, 147, 6, 9, P.GRASS)
	B._stamp(im, wall)
	# concrete ramp in front of the bays
	var rp := B._lay(im)
	Px.poly(rp, B._pv([8, 157, 80, 157, 83, 163, 5, 163]), P.STONE[2])
	Px.rect(rp, 8, 157, 72, 1, P.STONE[4])
	for gx in range(12, 80, 6):
		Px.line(rp, gx, 159, gx - 1, 162, P.STONE[1])
	B._stamp(im, rp)
	# fuel pump (red, glass globe, hose) and drums in the yard
	var dr2 := B._lay(im)
	_drum(dr2, 93, 139, 8, 12, P.GRASS)
	B._stamp(im, dr2)
	var pu := B._lay(im)
	B._box(pu, 84, 133, 9, 22, P.CLOTH_RED[3], P.CLOTH_RED[2], P.CLOTH_RED[1])
	Px.rect(pu, 86, 137, 5, 5, P.CANVAS[3])
	Px.rect(pu, 86, 137, 5, 1, P.INK_SOFT)
	Px.rect(pu, 83, 155, 11, 3, P.STONE[2])
	Px.rect(pu, 83, 155, 11, 1, P.STONE[3])
	B._stamp(im, pu)
	var gl := B._lay(im)
	Px.ellipse(gl, 88.0, 129.5, 3.5, 3.5, P.ICE[2])
	Px.put(gl, 87, 128, P.WHITE)
	B._stamp(im, gl)
	var hs := B._lay(im)
	Px.line(hs, 93, 140, 95, 146, P.INK_SOFT)
	Px.line(hs, 95, 146, 93, 151, P.INK_SOFT)
	B._stamp(im, hs)
	var dr1 := B._lay(im)
	_drum(dr1, 93, 150, 8, 12, P.CLOTH_RED)
	B._stamp(im, dr1)
	return im
