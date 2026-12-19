extends RefCounted
## Stage 3-4 industry and power buildings: research hut, mine, smelter, machine shop, coal generator, wind
## turbine, power pole, well, oil pump, plus the v0.2.1 workshops (see "Workshops" at the end). Same canvas /
## origin / outline conventions as buildings.gd (whose helpers this file reuses through B): canvas = W*32 + 2*M
## wide, `rise` px of headroom above the footprint, origin = bottom-centre of the footprint. Every
## building/<kind> also gets building/<kind>.shadow.
## Extra sprites (naming contract, the stage 3 view codes against these):
##   building/smelter.glow, building/coal_generator.glow: same canvas + origin as the building, ONLY the
##     emissive pixels (opaque; everything else transparent). The night pass draws them over the darkness.
##   fx/turbine_rotor: looping anim (3-blade rotor, 8 frames = 1/3 turn, 8 fps), 48 x 48, origin = hub.
##     Draw it at building/wind_turbine's origin + TURBINE_HUB; the view scales its speed by the wind.
##   fx/ore_pile/iron, fx/ore_pile/coal: small heaps, origin = heap foot; at the mine origin + MINE_PILE.
## Consts: LIGHTS + LIGHTS_MODERN (night_overlay LIT format), MODERN_WINDOWS, POLE_TOP / POLE_TOPS, WIRE_ANCHOR,
## TURBINE_HUB, MINE_PILE.
## Look: research hut, mine, smelter, well and the early workshops keep the stage 2 house style (chunky parts,
## INK outlines, top-left light, 3-4 tones per material). v0.2.3 redrew the modern industry and power kinds in a
## "clean and bright" look (see "Modern look"): light concrete, pale steel, glass, flat roofs and bright accent
## trims. Signatures: steel sawtooth hall + annex insulator (machine shop), power hall + boiler house + red-white
## banded stack (coal generator), white tubular tower + 3-blade rotor (wind turbine), steel monopole + crossarm
## (power pole), blast furnace + melt shop (steel mill), columns + heater + flare (refinery), pumpjack (oil
## pump), gable high-bay + yellow gantry (engine works), long flat hall + 3 vent stacks + container (arms
## factory), barrel vault + truck (vehicle factory), office tower + fuel canopy + 3-bay garage (depot).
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
	"machine_shop": Vector2i(42, -53),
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
	"machine_shop": [1.6, 0.45, 0.05, Vector2(1.3, 2.4)],
	"engine_works": [2.0, 0.5, 0.05, Vector2(2.5, 2.3)],
	"arms_factory": [2.2, 0.55, 0.04, Vector2(3.5, 2.3)],
	"vehicle_factory": [2.4, 0.55, 0.05, Vector2(1.9, 3.4)],
	"vehicle_depot": [2.0, 0.6, 0.03, Vector2(2.2, 1.1)],
}
## Redrawn (modern) kinds whose lit glass registers a night window band (s.windows).
const MODERN_WINDOWS := ["coal_generator", "machine_shop", "steel_mill", "refinery", "engine_works",
		"arms_factory", "vehicle_factory", "vehicle_depot"]
## Look-lk2: old-look kinds whose lit glass (FIRE[2..4]) glows at night too: the hut's round window, the mine's
## adit lantern, the smithy's window (+ its hearth, already on .glow), the arsenal's barred windows. The powder
## mill stays dark on purpose (no flame near powder: its window is unlit ICE glass).
const OLD_WINDOWS := ["research_hut", "mine", "smithy", "arsenal"]
## Look-lk2: kinds whose window band is taken from one area only (canvas px). The smithy's hearth glows through
## its .glow sprite already; a band from hearth to window would take in the sandstone between them, and the lit
## SANDSTONE tones read as window glass to grade.gdshader glass() (chromaticity near FIRE[4]).
const WINDOW_AREA := {"smithy": Rect2i(41, 67, 12, 11)}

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
	for k in ["machine_shop", "coal_generator", "research_hut", "mine"]:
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

## Look-lk2: P.BRICK one step darker (the shaded side of a brick stack / wall).
static func _brick_shade() -> Array:
	return [P.BRICK[0], P.BRICK[0], P.BRICK[1], P.BRICK[2], P.BRICK[2]]

## Look-lk2: light grey ashlar (P.STONE two steps up), for the powder mill's walls.
static func _stone_lite() -> Array:
	return [P.STONE[1], P.STONE[2], P.STONE[3], P.STONE[4], P.STONE[4]]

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

# --- Research hut (2x2) --------------------------------------------------------------------------------

## Research hut: honey clapboard hut under a blue observatory dome with an open slit, a brass telescope
## poking out to the sky, a chalkboard easel with a planet sketch and a stack of books + a scroll.
static func _research_hut(seed: int) -> Image:
	var r := Px.rng(seed, 130)
	var im := B._canvas(2, 2, B.R2)          # 72 x 98, footprint rows 33..96, origin (36, 96)
	var wall := B._lay(im)
	_hut_boards(wall, 13, 60, 46, 30, r)
	B._post(wall, 13, 60, 4, 30, P.WOOD)
	B._post(wall, 55, 60, 4, 30, P.WOOD)
	B._masonry(wall, 12, 89, 48, 7, r, 4)   # look-lk2b: dressed stone plinth, two staggered courses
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
	# look-lk2b: a 4-tone cel ramp (deep shadow low right), raised ribs: a step darker than the panel they
	# cross with their lit left face a step up, and a small glint where the light from the top left strikes
	Px.shaded_ellipse(dome, 36.0, 61.0, 24.0, 27.0, P.WATER, 0, 3)
	dome.fill_rect(Rect2i(0, 61, 72, 37), Color(0, 0, 0, 0))
	var wi := {}
	for i in 4:
		wi[(P.WATER[i] as Color).to_rgba32()] = i
	for y in range(34, 61):
		var dy := (y + 0.5 - 61.0) / 27.0
		var hw := 24.0 * sqrt(maxf(1.0 - dy * dy, 0.0))
		for k: float in [-0.74, -0.4, 0.4, 0.74]:
			var x := roundi(36.0 + k * hw)
			var ti: int = wi.get(dome.get_pixel(x, y).to_rgba32(), -1)
			if ti < 0:
				continue
			Px.put(dome, x, y, P.WATER[ti - 1] if ti > 0 else P.INK_SOFT)
			if ti < 3 and wi.has(dome.get_pixel(x - 1, y).to_rgba32()):
				Px.put(dome, x - 1, y, P.WATER[ti + 1])
	for g: Vector2i in [Vector2i(23, 48), Vector2i(24, 47), Vector2i(25, 46), Vector2i(26, 45), Vector2i(25, 47)]:
		Px.put(dome, g.x, g.y, P.WATER[4])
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

## Look-lk2b: the research hut's board wall (cf. B._hboards): each board its own tone (a few a step darker), a
## lit top edge, a darker grain streak, a butt joint whose cut end catches the light, nail heads by the posts;
## the bottom boards weathered a step darker (splash off the ground), the top ones in the dome rim's shadow.
static func _hut_boards(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator) -> void:
	var by := y
	while by < y + h:
		var bh := mini(4, y + h - by)
		var t := 1 if by >= y + h - 9 or r.randf() < 0.25 else 2
		Px.rect(im, x, by, w, bh, P.PLANK[t])
		Px.rect(im, x, by, w, 1, P.PLANK[t + 1])
		if by + bh - 1 < y + h:
			Px.rect(im, x, by + bh - 1, w, 1, P.INK_SOFT)
		Px.rect(im, r.randi_range(x + 4, x + w - 12), by + 1 + r.randi_range(0, maxi(bh - 3, 0)), r.randi_range(3, 7), 1, P.PLANK[t - 1])
		var jx := r.randi_range(x + 6, x + w - 8)
		Px.rect(im, jx, by, 1, bh - 1, P.INK_SOFT)
		Px.put(im, jx + 1, by, P.PLANK[3])
		Px.put(im, x + 4, by + 1, P.INK_SOFT)
		Px.put(im, x + w - 5, by + 1, P.INK_SOFT)
		by += 4
	Px.rect(im, x, y, w, 3, P.PLANK[0])           # under the dome rim
	Px.rect(im, x + 5, y + 4, w - 5, 1, P.PLANK[1])

# --- Mine (2x2) ----------------------------------------------------------------------------------------

## Look-lk2b: a squared mine post with chamfered edges. Light from the top left: the left chamfer is the brightest
## face (WOOD[4]), the front face WOOD[3] with grain streaks and one drying check, the right chamfer in shade
## (WOOD[1]); a darker joint row just under the cap.
static func _squared_post(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator) -> void:
	Px.rect(im, x, y, w, h, P.WOOD[3])
	for k in 3:
		Px.rect(im, x + 1 + r.randi_range(0, w - 3), y + 4 + r.randi_range(0, h - 12), 1, r.randi_range(3, 7), P.WOOD[2])
	Px.rect(im, x + 1 + r.randi_range(0, w - 4), y + 8 + r.randi_range(0, h - 20), 1, r.randi_range(5, 7), P.WOOD[1])
	Px.rect(im, x, y, 1, h, P.WOOD[4])
	Px.rect(im, x + w - 1, y, 1, h, P.WOOD[1])
	Px.rect(im, x + 1, y + 1, w - 2, 1, P.WOOD[2])

## Look-lk2b: a squared cap beam with chamfered edges: top face WOOD[3], the upper chamfer (facing up and out, the
## brightest) WOOD[4], front face WOOD[3] with grain and a check, the lower chamfer in shade WOOD[1]; the sawn left
## end catches the light, the right end is a step darker.
static func _squared_cap(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator) -> void:
	Px.rect(im, x, y, w, h, P.WOOD[3])
	for k in 4:
		Px.rect(im, x + 3 + r.randi_range(0, w - 12), y + 2 + r.randi_range(0, h - 4), r.randi_range(3, 7), 1, P.WOOD[2])
	Px.rect(im, x + 8 + r.randi_range(0, w - 20), y + 3, r.randi_range(5, 8), 1, P.WOOD[1])
	Px.rect(im, x, y + 1, w, 1, P.WOOD[4])
	Px.rect(im, x, y + h - 1, w, 1, P.WOOD[1])
	Px.rect(im, x, y + 1, 1, h - 2, P.WOOD[4])
	Px.rect(im, x + w - 1, y + 1, 1, h - 2, P.WOOD[2])

## Look-lk2b: the sawn end of a round pole, 5 x 5: bark rim (lit WOOD[2] top/left, shaded WOOD[1] right/bottom),
## pale end grain PLANK[3] with a growth ring rolling into shade at the lower right and the pith.
static func _log_end(im: Image, x: int, y: int) -> void:
	Px.rect(im, x + 1, y, 3, 1, P.WOOD[2])
	Px.rect(im, x, y + 1, 1, 3, P.WOOD[2])
	Px.rect(im, x + 4, y + 1, 1, 3, P.WOOD[1])
	Px.rect(im, x + 1, y + 4, 3, 1, P.WOOD[1])
	Px.rect(im, x + 1, y + 1, 3, 3, P.PLANK[3])
	Px.put(im, x + 3, y + 2, P.PLANK[2])
	Px.rect(im, x + 2, y + 3, 2, 1, P.PLANK[2])
	Px.put(im, x + 2, y + 2, P.PLANK[1])

## Rocky outcrop (mountain stone): body, lit top facet, shaded right facet, a highlight along the crest.
## Look-lk2: `cracks` = [x0, y0, x1, y1, tone] runs: a dark groove (MOUNTAIN[tone]) with its lit lower-right
## lip one tone up (light from the top left), so the rock reads as split stone, not a flat fill.
static func _rock(im: Image, body: Array, top: Array, side: Array, cracks: Array = []) -> void:
	var l := B._lay(im)
	Px.poly(l, B._pv(body), P.MOUNTAIN[2])
	Px.poly(l, B._pv(top), P.MOUNTAIN[3])
	Px.poly(l, B._pv(side), P.MOUNTAIN[1])
	for i in range(0, top.size() - 6, 2):
		Px.line(l, top[i], top[i + 1], top[i + 2], top[i + 3], P.MOUNTAIN[4])
	for i in range(0, cracks.size(), 5):
		var t: int = cracks[i + 4]
		Px.line(l, cracks[i] + 1, cracks[i + 1] + 1, cracks[i + 2] + 1, cracks[i + 3] + 1, P.MOUNTAIN[t + 2])
		Px.line(l, cracks[i], cracks[i + 1], cracks[i + 2], cracks[i + 3], P.MOUNTAIN[t])
	B._stamp(im, l)

## Mine: a timbered adit cut into a grassy rocky knoll, rails on sleepers running out of the dark tunnel, an ore
## cart, a hanging lantern and a pickaxe. Look-lk2b: squared chamfered timbers, lagging pole ends over the cap.
## The right front corner stays clear for fx/ore_pile (MINE_PILE).
static func _mine(seed: int) -> Image:
	var r := Px.rng(seed, 131)
	var im := B._canvas(2, 2, B.R2)
	# knoll: big back mound + two shoulder rocks
	_rock(im, [7, 86, 9, 58, 19, 42, 33, 33, 48, 33, 60, 42, 66, 58, 66, 86],
		[9, 58, 19, 42, 33, 33, 48, 33, 43, 41, 29, 45, 17, 56], [48, 33, 60, 42, 66, 58, 66, 86, 57, 86, 56, 56, 50, 42],
		[11, 50, 14, 56, 1, 14, 46, 17, 49, 1, 9, 62, 17, 60, 1, 58, 46, 60, 52, 0, 62, 54, 64, 59, 0])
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
		[18, 62, 23, 72, 23, 92, 18, 92, 18, 72], [6, 81, 10, 87, 1, 4, 79, 11, 78, 1])
	_rock(im, [49, 84, 51, 68, 58, 60, 67, 63, 70, 72, 70, 84], [51, 68, 58, 60, 67, 63, 62, 67, 54, 71],
		[67, 63, 70, 72, 70, 84, 64, 84, 63, 69], [54, 74, 57, 80, 1, 52, 77, 60, 76, 1])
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
	# look-lk2b: sawn sleepers under the rails, wider than the gauge (3 px past each rail): lit top face, shaded
	# front face, the sunlit left end showing its end grain, the far end in shade, a spike beside each rail
	for sy in [82, 86, 90, 94]:
		var off: int = ((sy - 82) * 4) / 14
		var lx: int = 32 - off - 3
		var rx: int = 41 + off + 3
		Px.rect(rl, lx, sy, rx - lx + 1, 2, P.PLANK[1])
		Px.rect(rl, lx, sy, rx - lx + 1, 1, P.PLANK[2])
		Px.put(rl, lx, sy, P.PLANK[3])
		Px.put(rl, lx, sy + 1, P.PLANK[2])
		Px.put(rl, rx, sy + 1, P.PLANK[0])
		Px.put(rl, lx + 2, sy, P.METAL[2])
		Px.put(rl, rx - 2, sy, P.METAL[2])
	Px.line(rl, 32, 82, 28, 96, P.METAL[3])
	Px.line(rl, 33, 82, 29, 96, P.METAL[1])
	Px.line(rl, 40, 82, 44, 96, P.METAL[3])
	Px.line(rl, 41, 82, 45, 96, P.METAL[1])
	B._stamp(im, rl)
	# look-lk2b: lagging poles laid over the cap and run back into the hill, their sawn ends (end grain) facing out
	var lg := B._lay(im)
	for k in 6:
		_log_end(lg, 21 + k * 5, 39)
	B._stamp(im, lg)
	# timber set: two squared posts + cap with chamfered edges (look-lk2b), knee braces
	var tr := Px.rng(seed, 137)
	var fr := B._lay(im)
	_squared_post(fr, 22, 50, 5, 38, tr)
	_squared_post(fr, 45, 50, 5, 38, tr)
	_squared_cap(fr, 19, 45, 34, 6, tr)
	B._stamp(im, fr)
	# braces: front face WOOD[3]; the left one's upper chamfer faces the light, its lower one is in shade; the right
	# one leans the other way, so both its chamfers sit near the face tone (lower one a step down)
	var kb := B._lay(im)
	Px.line(kb, 27, 56, 31, 52, P.WOOD[3], 2)
	Px.line(kb, 27, 56, 31, 52, P.WOOD[4])
	Px.line(kb, 29, 56, 32, 53, P.WOOD[1])
	Px.put(kb, 28, 57, P.WOOD[1])
	Px.line(kb, 44, 56, 40, 52, P.WOOD[3], 2)
	Px.line(kb, 43, 56, 40, 53, P.WOOD[2])
	Px.put(kb, 44, 57, P.WOOD[2])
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
	B._masonry(ch, 29, 10, 14, 34, Px.rng(seed, 133), 4, P.BRICK)
	B._masonry(ch, 39, 10, 4, 34, Px.rng(seed, 133), 4, _brick_shade())
	Px.rect(ch, 29, 10, 1, 34, P.BRICK[4])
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
# Modern machine shop: a four-tooth steel sawtooth hall (glazed north lights, skylight strips, teal trims), a
# white precast front with a glass ribbon and a lit open bay where a lathe stands behind folded teal doors, a
# teal cog plaque, and on the right a low annex with a switch cabinet and the insulator the power wire meets.

static func _machine_shop(seed: int) -> Image:
	var im := B._canvas(3, 3, B.R3)          # 104 x 141, origin (52, 139)
	var teal: Array = P.CLOTH_TEAL
	_saw2(im, 6, 4, 17, 90, 12, 34, teal, 0.4, seed + 5)   # eaves y 90, ridges y 78, back to y 44
	# low annex (right): flat roof with a teal fascia, glass band, conduit up to the insulator
	var an := B._lay(im)
	_roof_flat(an, 74, 92, 25, 9, teal)      # y 92..100
	_wall(an, 75, 101, 23, 33)               # y 101..133
	_glass(an, 78, 105, 17, 4, 6, 0.5, seed + 9)
	Px.rect(an, 93, 101, 1, 20, P.METAL[4])
	Px.rect(an, 94, 101, 1, 20, P.METAL[2])
	B._stamp(im, an)
	# hall front
	var wl := B._lay(im)
	_wall(wl, 6, 90, 68, 44)                 # y 90..133
	Px.rect(wl, 6, 90, 68, 2, teal[2])
	Px.rect(wl, 6, 92, 68, 1, teal[1])
	_glass(wl, 10, 96, 60, 6, 6, 0.5, seed + 3)
	Px.rect(wl, 25, 107, 24, 27, P.METAL[2])   # open bay frame
	Px.rect(wl, 25, 107, 24, 1, P.METAL[4])
	Px.rect(wl, 26, 109, 22, 24, P.GRAVEL[1])
	Px.rect(wl, 26, 109, 22, 1, P.INK_SOFT)
	Px.rect(wl, 27, 110, 20, 1, P.FIRE[3])     # lamp strip
	for lx in range(28, 47, 5):
		Px.put(wl, lx, 110, P.FIRE[4])
	Px.rect(wl, 26, 129, 22, 4, P.GRAVEL[2])
	Px.rect(wl, 26, 129, 22, 1, P.GRAVEL[3])
	Px.rect(wl, 30, 125, 1, 4, P.METAL[2])     # lathe legs, bed, headstock, tailstock, work piece
	Px.rect(wl, 42, 125, 1, 4, P.METAL[2])
	B._box(wl, 29, 122, 16, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	B._box(wl, 29, 117, 6, 5, teal[3], teal[2], teal[1])
	B._box(wl, 41, 119, 4, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(wl, 35, 119, 6, 1, P.METAL[4])
	Px.rect(wl, 35, 120, 6, 1, P.METAL[2])
	for fx in [49, 53, 57]:                    # folded door leaves
		B._box(wl, fx, 108, 4, 25, teal[3], teal[2], teal[1])
	Px.rect(wl, 23, 106, 40, 1, P.METAL[1])    # door track
	B._box(wl, 63, 110, 9, 9, teal[3], teal[2], teal[1])   # cog plaque
	Px.ellipse(wl, 67.5, 114.5, 3.2, 3.2, P.BRASS[3])
	Px.ellipse(wl, 67.5, 114.5, 1.2, 1.2, teal[1])
	for d: Vector2i in [Vector2i(67, 110), Vector2i(67, 118), Vector2i(63, 114), Vector2i(71, 114)]:
		Px.put(wl, d.x, d.y, P.BRASS[3])
	_glass(wl, 11, 116, 5, 16, 5, 1.0, seed)  # glazed office door under a canopy
	Px.rect(wl, 8, 112, 11, 2, teal[2])
	Px.rect(wl, 8, 113, 11, 1, teal[1])
	B._stamp(im, wl)
	# switch cabinet in front of the annex
	var cb := B._lay(im)
	B._box(cb, 79, 116, 13, 17, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(cb, 85, 117, 1, 15, P.METAL[2])
	_bolt_sign(cb, 81, 119)
	B._stamp(im, cb)
	_insulator2(im, 92, 86)                  # top (94, 86) = WIRE_ANCHOR (42, -53)
	# conduit pipes along the foot of the hall
	var pp := B._lay(im)
	_pipe_h(pp, 60, 131, 14)
	_pipe_h(pp, 57, 134, 15)
	B._stamp(im, pp)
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

## Night-safe yellow accent ramp (4 steps): no BRASS[1]/[2]/[4], so it never glows inside a window band.
static func _yel() -> Array:
	return [P.BRASS[0], P.ROOF[4], P.BRASS[3], P.WOOL[3]]

## Orange accent ramp (4 steps).
static func _org() -> Array:
	return [P.ROOF[1], P.ROOF[2], P.ROOF[3], P.ROOF[4]]

## Quad on a roof slope whose front edge runs a -> b: the part between u0..u1 along the edge, pushed back
## (up the screen) by j0..j1 px of depth.
static func _sq(a: Vector2, b: Vector2, u0: float, u1: float, j0: float, j1: float) -> PackedVector2Array:
	var p := a.lerp(b, u0)
	var q := a.lerp(b, u1)
	return PackedVector2Array([p - Vector2(0, j0), q - Vector2(0, j0), q - Vector2(0, j1), p - Vector2(0, j1)])

## Glazed strip on a roof slope (front edge a -> b, u0..u1 across, j0..j1 deep): steel frame, panes pl px deep,
## ICE sky glass or (hash < lit) warm lit glass.
static func _sky(im: Image, a: Vector2, b: Vector2, u0: float, u1: float, j0: float, j1: float, pl: int, lit: float, seed: int) -> void:
	Px.poly(im, _sq(a, b, u0, u1, j0, j1), P.METAL[2])
	var du := 1.5 / maxf(1.0, absf(b.x - a.x))
	var j := j0 + 1.0
	var i := 0
	while j + 2.0 <= j1:
		var je := minf(j + pl, j1 - 1.0)
		var c: Color = P.FIRE[3] if Px.rand01(i, seed, 43) < lit else P.ICE[1]
		Px.poly(im, _sq(a, b, u0 + du, u1 - du, j, je), c)
		j = je + 1.0
		i += 1

## Modern sawtooth roof: n teeth tw px wide from x0, eaves at y `ye`, each rising th px to a north-light ridge on
## its right, dp px deep. Pale steel slopes with seams and a glazed strip, a white gable with an accent trim and a
## small window. Teeth are stamped right to left so each ridge's outline sits over the valley beside it.
static func _saw2(im: Image, x0: int, n: int, tw: int, ye: int, th: int, dp: int, trim: Array, lit: float, seed: int) -> void:
	for k in range(n - 1, -1, -1):
		var xa := x0 + k * tw
		var xb := xa + tw
		var a := Vector2(xa, ye)
		var b := Vector2(xb, ye - th)
		var l := B._lay(im)
		Px.poly(l, _sq(a, b, 0.0, 1.0, 0.0, float(dp)), P.METAL[3])
		for j in range(4, dp, 4):
			Px.line(l, xa, ye - j, xb - 1, ye - th - j, P.METAL[4])
		Px.rect(l, xb - 1, ye - th - dp, 1, dp, P.ICE[2])
		_sky(l, a, b, 0.4, 0.8, 4.0, float(dp - 4), 5, lit, seed + k)
		Px.poly(l, B._pv([xa, ye, xb, ye - th, xb, ye]), P.WOOL[2])
		Px.rect(l, xb - 1, ye - th, 1, th, P.WOOL[1])
		Px.line(l, xa, ye - 1, xb - 1, ye - th, trim[2])
		Px.line(l, xa + 1, ye - 1, xb - 1, ye - th + 1, trim[1])
		_glass(l, xb - 6, ye - 5, 4, 3, 4, lit, seed + 17 + k)
		B._stamp(im, l)

## Green ammo crate (lid, stencil band); (x, y) top-left, w x h.
static func _crate(im: Image, x: int, y: int, w: int, h: int) -> void:
	var l := B._lay(im)
	B._box(l, x, y + 3, w, h - 3, P.LEAF[2], P.LEAF[1], P.LEAF[0])
	Px.rect(l, x, y, w, 3, P.LEAF[3])
	Px.rect(l, x, y, w, 1, P.LEAF[4])
	Px.rect(l, x + 1, y + 3, w - 2, 1, P.LEAF[0])
	Px.rect(l, x + 2, y + 5, w - 4, 1, P.WOOL[3])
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
	B._shingles(rf, B._pv([12, 5, 28, 5, 38, 18, 2, 18]), P.SHAKE, 3, 4, 5, seed + 41)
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
## swallow-tail pennant; the depot is public only). Every workshop sprite has a bare flag pole (no cloth; wood
## with a brass knob on the early workshops, pale steel on the modern ones) at the back left, tall enough that the flag clears the roofline. The view draws the flag:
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
	if not (MODERN_WINDOWS.has(kind) or OLD_WINDOWS.has(kind)) or not s.images.has(name):
		return
	var im: Image = s.images[name]
	var o: Vector2i = s.origins[name]
	if WINDOW_AREA.has(kind):
		var a: Rect2i = WINDOW_AREA[kind]
		im = im.get_region(a)
		o -= a.position
	var r: Rect2i = B._window_band(im, o)
	if r.size.x > 0 and r.size.y > 0:
		s.windows[name] = r
		B._glass_safe(s.images[name], s.origins[name], r)   # look-lk2b: no lit sandstone round the glass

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
	B._masonry(sk, x, y, w, h, Px.rng(seed, 240), 4, P.BRICK)
	var dw := maxi(2, w / 4)
	B._masonry(sk, x + w - dw, y, dw, h, Px.rng(seed, 241), 4, _brick_shade())
	Px.rect(sk, x, y, 1, h, P.BRICK[4])
	Px.rect(sk, x, y, w, 3, P.BRICK[1])                  # soot under the cap
	for by in range(y + 10, y + h - 8, 18):
		Px.rect(sk, x, by, w, 2, P.METAL[1])
		Px.rect(sk, x, by, w, 1, P.METAL[2])
	B._stamp(im, sk)
	var cap := B._lay(im)
	B._box(cap, x - 2, y - 4, w + 4, 5, P.STONE[4], P.STONE[3], P.STONE[1])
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
		Px.line(rf, xt, yt + 1, xb, yb - 1, P.METAL[3])
		Px.line(rf, xt + 1, yt + 1, xb + 1, yb - 1, P.METAL[1])
	var ym := (yt + yb) / 2
	var tm := float(ym - yt) / float(yb - yt)
	var xa := roundi(xl + (el - xl) * tm)
	var xz := roundi(xr + (er - xr) * tm)
	Px.rect(rf, xa, ym, xz - xa, 1, P.METAL[1])          # sheet lap
	Px.rect(rf, xa, ym + 1, xz - xa, 1, P.METAL[3])
	Px.line(rf, xl, yt, el, yb, P.METAL[4])
	Px.line(rf, xr - 1, yt, er - 1, yb, P.METAL[1])
	Px.rect(rf, el, yb - 2, er - el, 2, P.METAL[1])
	Px.rect(rf, xl, yt, xr - xl, 1, P.METAL[4])
	Px.rect(rf, xl, yt + 1, xr - xl, 1, P.METAL[3])
	B._stamp(im, rf)

## Slate roof (any polygon), courses of dark stone shingles.
static func _slate(im: Image, pts: PackedVector2Array, seed: int) -> void:
	var rf := B._lay(im)
	B._shingles(rf, pts, P.SLATE, 3, 4, 6, seed)
	B._stamp(im, rf)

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

## Upright drum (fuel, oil): painted body (ramp 1..3), ribs, lit left, lid ellipse.
static func _drum(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x, y + 1, w, h - 1, ramp[2])
	Px.rect(im, x, y + 1, 2, h - 1, ramp[3])
	Px.rect(im, x + w - 2, y + 1, 2, h - 1, ramp[1])
	for ry in [y + h / 3, y + 2 * h / 3]:
		Px.rect(im, x, ry, w, 1, ramp[1])
	Px.ellipse(im, x + w / 2.0 - 0.5, y + 1.0, w / 2.0, 1.6, ramp[3])
	Px.put(im, x + w - 3, y + 1, P.INK_SOFT)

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
	B._masonry(wall, 5, 61, 56, 30, r, 5, P.SANDSTONE)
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
	B._masonry(hf, 16, 81, 15, 9, Px.rng(seed, 253), 3, P.BRICK)
	Px.rect(hf, 16, 81, 15, 1, P.BRICK[4])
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
## Look-lk2b: the wheel hangs on a timber A-frame set into the race, with spray and drips off the paddles.
static func _powder_mill(seed: int) -> Image:
	var r := Px.rng(seed, 260)
	var im := B._canvas(2, 2, B.R2)          # 72 x 98, footprint rows 33..96, origin (36, 96)
	var o := B._origin(2, 2, B.R2)
	_pole(im, o, "powder_mill", 48)          # pole top (9, 8)
	var rf := B._lay(im)
	B._shingles(rf, B._pv([26, 24, 50, 65, 2, 65]), P.SHAKE, 3, 4, 5, seed + 261)
	B._stamp(im, rf)
	var bb := B._lay(im)
	B._beam(bb, 26, 23, 3, 64, P.WOOD)
	B._beam(bb, 26, 23, 49, 64, P.WOOD)
	Px.rect(bb, 24, 21, 4, 3, P.WOOD[3])
	B._stamp(im, bb)
	# stone ground floor + footing
	var wall := B._lay(im)
	B._masonry(wall, 5, 65, 42, 26, r, 5, _stone_lite())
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
	# Look-lk2b: timber A-frame carrying the axle: two raking legs from a bearing block under the hub down into the
	# race bed, halved round a bolted collar tie. Wet, weathered oak, so a step darker than the house timber
	# (lit left arrises, shaded right ones).
	var af := B._lay(im)
	Px.line(af, 55, 79, 50, 87, P.WOOD[2], 2)
	Px.line(af, 55, 79, 50, 87, P.WOOD[3])
	Px.line(af, 58, 79, 63, 87, P.WOOD[2], 2)
	Px.line(af, 59, 79, 64, 87, P.WOOD[1])
	Px.rect(af, 52, 83, 11, 2, P.WOOD[2])
	Px.rect(af, 52, 83, 11, 1, P.WOOD[3])
	for bx in [52, 62]:
		Px.put(af, bx, 84, P.METAL[2])
	Px.rect(af, 54, 78, 7, 3, P.WOOD[2])
	Px.rect(af, 54, 78, 7, 1, P.WOOD[3])
	Px.rect(af, 54, 80, 7, 1, P.WOOD[1])
	Px.rect(af, 60, 79, 1, 1, P.WOOD[1])
	B._stamp(im, af)
	var hb := B._lay(im)
	Px.shaded_ellipse(hb, c.x, c.y, 3.0, 3.0, P.METAL, 1, 3)
	Px.put(hb, roundi(c.x), roundi(c.y), P.INK_SOFT)
	B._stamp(im, hb)
	_mill_spray(im)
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

## Look-lk2b: water on the powder mill wheel, painted straight onto the sprite (no ink rings on droplets). The race
## runs left to right, so the wheel turns with its foot going right: paddles enter the water on the left with a
## splash, rise out of it on the right streaming drips, and the water breaks white round the two frame legs.
## Only the FOAM tone and the WATER ramp: nothing here lights at night.
static func _mill_spray(im: Image) -> void:
	# legs go under the waterline: a bow wave on each leg's upstream (left) face, a wake off its downstream one
	for x0 in [49, 62]:
		for x in range(x0, x0 + 4):
			Px.put(im, x, 89, P.WATER[3])
			Px.put(im, x, 90, P.WATER[2])
		Px.put(im, x0, 88, P.FOAM)
		Px.put(im, x0, 89, P.FOAM)
		Px.put(im, x0 + 3, 89, P.FOAM)
	# churn where the paddles bite (left) and leave (right) the water
	for p in [Vector2i(46, 88), Vector2i(47, 87), Vector2i(48, 86), Vector2i(46, 86), Vector2i(53, 88), Vector2i(54, 89),
			Vector2i(60, 88), Vector2i(61, 89), Vector2i(66, 88), Vector2i(67, 87)]:
		Px.put(im, p.x, p.y, P.FOAM)
	for p in [Vector2i(45, 85), Vector2i(49, 85), Vector2i(47, 84)]:
		Px.put(im, p.x, p.y, P.WATER[3])
	# drips streaming off the rising paddles (right side, below each paddle)
	for p in [Vector2i(69, 80), Vector2i(66, 85), Vector2i(70, 70)]:
		Px.put(im, p.x, p.y, P.FOAM)
		Px.put(im, p.x, p.y + 1, P.WATER[3])
		Px.put(im, p.x, p.y + 2, P.WATER[2])

# --- Arsenal (3x3) ---------------------------------------------------------------------------------------

## Look-lk2b: dressed long-and-short quoins up both arsenal corners, seven blocks of 5 px on dark mortar joints
## like the brick's. Each block is chamfered: lit top and left arrises, shaded right and bottom ones, a few tool
## marks. The left blocks stand proud of the brick and throw a 1 px shadow onto it (light from the top left).
static func _quoins(im: Image, r: RandomNumberGenerator) -> void:
	for k in 7:
		var qy := 90 + k * 6
		var qw := 6 if k % 2 == 0 else 9
		for qx in [6, 98 - qw]:
			Px.rect(im, qx, qy, qw, 6, P.INK_SOFT)
			Px.rect(im, qx, qy, qw, 5, P.STONE[3])
			Px.rect(im, qx, qy, qw, 1, P.STONE[4])
			Px.rect(im, qx, qy, 1, 5, P.STONE[4])
			Px.rect(im, qx + qw - 1, qy + 1, 1, 4, P.STONE[2])
			Px.rect(im, qx + 1, qy + 4, qw - 1, 1, P.STONE[1])
			Px.put(im, qx + 1 + r.randi_range(1, qw - 4), qy + r.randi_range(2, 3), P.STONE[2])
			if qx == 6:
				Px.rect(im, qx + qw, qy + 1, 1, 5, P.BRICK[0])

## Look-lk2b: the arsenal's plinth, one dark course of dressed stone standing 1 px proud of the walls, its
## splayed weathering on top catching the light, long blocks with lit left ends, a shadow line at the ground.
static func _plinth(im: Image, x: int, y: int, w: int, r: RandomNumberGenerator) -> void:
	Px.rect(im, x, y, w, 7, P.STONE[1])
	Px.rect(im, x, y, w, 1, P.STONE[4])
	Px.rect(im, x, y + 1, w, 1, P.STONE[3])
	Px.rect(im, x, y + 6, w, 1, P.STONE[0])
	Px.rect(im, x, y + 2, 1, 4, P.STONE[2])
	var sx := x + r.randi_range(8, 12)
	while sx < x + w - 6:
		Px.rect(im, sx, y + 2, 1, 4, P.INK_SOFT)
		Px.put(im, sx, y + 1, P.STONE[2])
		Px.rect(im, sx + 1, y + 2, 1, 3, P.STONE[2])
		Px.put(im, sx + 1, y + 1, P.STONE[4])
		Px.put(im, sx + 4 + r.randi_range(0, 3), y + 3 + r.randi_range(0, 1), P.STONE[2])
		sx += r.randi_range(11, 15)

## Arsenal: a symmetric brick armoury with stone quoins and cornice under an iron hip roof, a stone pediment
## with a brass star, two arched plank doors, barred windows, a rack of muskets on the left wall and a field
## cannon on its carriage at the right front.
## Look-lk2b: chamfered long-and-short quoins and a dark stone plinth with a lit splayed top.
static func _arsenal(seed: int) -> Image:
	var r := Px.rng(seed, 270)
	var im := B._canvas(3, 3, B.R3)          # 104 x 141, footprint rows 44..139, origin (52, 139)
	var o := B._origin(3, 3, B.R3)
	_pole(im, o, "arsenal", 70)              # pole top (14, 14)
	_iron_roof(im, 24, 80, 50, 3, 101, 86)
	# brick walls, stone quoins, footing
	var wall := B._lay(im)
	B._masonry(wall, 6, 90, 92, 43, r, 4, P.BRICK)
	_quoins(wall, r)
	_plinth(wall, 4, 132, 96, r)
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
		Px.rect(wall, wx, 103, 10, 8, P.FIRE[3])           # lamplit glass (glows at night)
		Px.rect(wall, wx + 5, 103, 5, 8, P.FIRE[2])
		Px.rect(wall, wx + 1, 104, 2, 1, P.FIRE[4])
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
# Modern engine plant: a high-bay assembly hall with its gable to the front (pale steel standing-seam slopes,
# ridge vent, skylights, white gable with a yellow fascia and clerestory), a yellow roll-up door, and on the
# right a yellow semi-gantry crane lowering its hook onto a teal engine on a test stand, in front of a test
# cell whose exhaust stack is the tall mark of the silhouette.

static func _engine_works(seed: int) -> Image:
	var rise: int = WORKSHOP_SPEC["engine_works"][2]
	var im := B._canvas(3, 3, rise)          # 104 x 141, origin (52, 139)
	var o := B._origin(3, 3, rise)
	var yel := _yel()
	var teal: Array = P.CLOTH_TEAL
	_pole_steel(im, o, "engine_works", 58)   # pole top (12, 18); its foot hides behind the hall roof
	# test cell (back right): flat roof with a yellow fascia, glass band, plant; exhaust stack on the roof
	var tc := B._lay(im)
	_roof_flat(tc, 68, 56, 31, 10, yel)      # y 56..65
	_wall(tc, 69, 66, 29, 22)                # y 66..87
	_glass(tc, 72, 70, 23, 4, 5, 0.4, seed + 11)
	B._stamp(im, tc)
	_hvac(im, 87, 57, 9, 6)
	var st := B._lay(im)
	_cyl(st, 76, 16, 5, 46, P.METAL)         # y 16..61
	_cyl(st, 76, 22, 5, 3, yel)
	B._box(st, 75, 12, 7, 4, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(st, 76, 12, 5, 1, P.INK_SOFT)
	B._stamp(im, st)
	# high-bay hall: gable eaves (6, 96) / (70, 96), ridge (38, 80), 42 px deep
	var a := Vector2(6, 96)
	var r := Vector2(38, 80)
	var c := Vector2(70, 96)
	var dp := 42.0
	var hr := B._lay(im)
	Px.poly(hr, _sq(a, r, 0.0, 1.0, 0.0, dp), P.METAL[4])
	Px.poly(hr, _sq(r, c, 0.0, 1.0, 0.0, dp), P.METAL[3])
	for j in range(5, 42, 5):
		Px.line(hr, 6, 96 - j, 37, 80 - j, P.METAL[3])
		Px.line(hr, 39, 81 - j, 69, 96 - j, P.METAL[2])
	_sky(hr, a, r, 0.3, 0.7, 4.0, dp - 4.0, 5, 0.3, seed + 3)
	_sky(hr, r, c, 0.3, 0.7, 4.0, dp - 4.0, 5, 0.3, seed + 4)
	Px.rect(hr, 36, 41, 4, 38, P.METAL[2])   # ridge vent
	Px.rect(hr, 36, 41, 1, 38, P.METAL[4])
	for vy in range(43, 78, 3):
		Px.rect(hr, 37, vy, 3, 1, P.METAL[1])
	Px.poly(hr, B._pv([6, 96, 38, 80, 70, 96]), P.WOOL[2])
	Px.line(hr, 6, 95, 37, 80, yel[2], 2)
	Px.line(hr, 38, 80, 69, 95, yel[2], 2)
	Px.line(hr, 7, 97, 37, 82, yel[1])
	Px.line(hr, 39, 82, 68, 96, yel[1])
	_glass(hr, 26, 89, 24, 4, 6, 0.5, seed + 5)   # gable clerestory
	B._stamp(im, hr)
	# hall front: white precast, glass ribbon, yellow roll-up, glazed door under a canopy, louvres
	var wl := B._lay(im)
	_wall(wl, 6, 96, 64, 38)                 # y 96..133
	_glass(wl, 9, 100, 58, 4, 6, 0.45, seed + 6)
	_rollup(wl, 27, 111, 22, 22, yel)        # leaf y 111..132
	_glass(wl, 11, 116, 5, 16, 5, 1.0, seed + 7)
	Px.rect(wl, 9, 112, 10, 2, yel[2])
	Px.rect(wl, 9, 113, 10, 1, yel[1])
	Px.rect(wl, 54, 113, 11, 9, P.METAL[2])
	for ly in range(114, 121, 2):
		Px.rect(wl, 55, ly, 9, 1, P.METAL[3])
	B._stamp(im, wl)
	# yard pad with a hazard edge
	var pd := B._lay(im)
	Px.rect(pd, 70, 130, 31, 7, P.WOOL[2])
	Px.rect(pd, 70, 130, 31, 1, P.WOOL[3])
	_hazard(pd, 70, 134, 31, 2)
	Px.rect(pd, 70, 136, 31, 1, P.GRAVEL[3])
	B._stamp(im, pd)
	# semi-gantry: yellow box girder (Warren lattice) from the hall side out to one leg
	var gt := B._lay(im)
	B._box(gt, 70, 84, 30, 6, yel[3], yel[2], yel[1])
	for gx in range(71, 97, 4):
		Px.line(gt, gx, 85, gx + 2, 88, yel[1])
		Px.line(gt, gx + 2, 88, gx + 4, 85, yel[1])
	B._box(gt, 95, 90, 4, 43, yel[3], yel[2], yel[1])   # leg y 90..132
	_hazard(gt, 95, 122, 4, 6)
	B._box(gt, 92, 131, 10, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(gt, 94, 93, 3, 3, P.METAL[2])   # work lamp on the leg
	Px.put(gt, 94, 95, P.FIRE[4])
	B._stamp(im, gt)
	# teal engine (block, three heads, pulley) on a steel test stand
	var en := B._lay(im)
	B._box(en, 72, 123, 23, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(en, 74, 126, 2, 6, P.METAL[2])
	Px.rect(en, 90, 126, 2, 6, P.METAL[2])
	B._box(en, 74, 111, 19, 12, teal[3], teal[2], teal[1])
	for hx in [76, 81, 86]:
		B._box(en, hx, 108, 5, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	for ry in [115, 119]:
		Px.rect(en, 82, ry, 10, 1, teal[1])
	Px.ellipse(en, 78.5, 117.0, 3.0, 3.0, P.METAL[2])
	Px.ellipse(en, 78.0, 116.5, 1.8, 1.8, P.METAL[3])
	Px.put(en, 78, 117, P.INK_SOFT)
	B._stamp(im, en)
	# trolley, twin cables, hook block and chains onto the heads
	var tr := B._lay(im)
	B._box(tr, 79, 90, 8, 4, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(tr, 81, 94, 1, 8, P.METAL[1])
	Px.rect(tr, 84, 94, 1, 8, P.METAL[1])
	B._box(tr, 79, 102, 8, 4, yel[3], yel[2], yel[1])
	Px.line(tr, 80, 106, 78, 108, P.METAL[1])
	Px.line(tr, 85, 106, 88, 108, P.METAL[1])
	B._stamp(im, tr)
	return im

# --- Arms factory (4x3) ----------------------------------------------------------------------------------
# Modern munitions plant: one long flat-roofed hall (red fascia) with six rooflights and three slim steel vent
# stacks, a gridded glass band, red accent stripe, glazed entrance, red loading door and an explosives placard;
# in the yard a green shipping container, green ammo crates on a pallet and a tall floodlight mast.

static func _arms_factory(seed: int) -> Image:
	var rise: int = WORKSHOP_SPEC["arms_factory"][2]
	var im := B._canvas(4, 3, rise)          # 136 x 145, origin (68, 143)
	var o := B._origin(4, 3, rise)
	var red: Array = P.CLOTH_RED
	_pole_steel(im, o, "arms_factory", 66)   # pole top (12, 18)
	# floodlight mast (yard, far right)
	var ms := B._lay(im)
	Px.rect(ms, 131, 39, 2, 94, P.METAL[3])
	Px.rect(ms, 131, 39, 1, 94, P.METAL[4])
	B._box(ms, 124, 34, 9, 5, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.rect(ms, 125, 38, 7, 1, P.FIRE[4])
	B._box(ms, 129, 131, 6, 3, P.METAL[4], P.METAL[3], P.METAL[2])
	B._stamp(im, ms)
	# hall roof: membrane, red fascia
	var rf := B._lay(im)
	_roof_flat(rf, 6, 58, 100, 38, red)      # y 58..95
	B._stamp(im, rf)
	# six rooflights in two rows: pale kerb boxes with glass
	var rl := B._lay(im)
	for ry in [64, 78]:
		for rx in [12, 44, 76]:
			B._box(rl, rx, ry, 18, 8, P.WOOL[3], P.WOOL[2], P.GRAVEL[2])
			_glass(rl, rx + 2, ry + 2, 14, 3, 5, 0.3, seed + rx + ry)
	B._stamp(im, rl)
	# three slim steel vent stacks with red bands, standing on the roof's back half
	for sx in [33, 65, 97]:
		var st := B._lay(im)
		_cyl(st, sx, 22, 6, 46, P.METAL)     # y 22..67
		_cyl(st, sx, 26, 6, 3, red)
		B._box(st, sx - 1, 18, 8, 4, P.METAL[4], P.METAL[3], P.METAL[2])
		Px.rect(st, sx, 18, 6, 1, P.INK_SOFT)
		B._stamp(im, st)
	# front wall
	var wl := B._lay(im)
	_wall(wl, 6, 96, 100, 38)                # y 96..133
	_glass(wl, 10, 101, 92, 8, 4, 0.4, seed + 5)
	Px.rect(wl, 10, 104, 92, 1, P.METAL[2])  # transom
	Px.rect(wl, 6, 111, 100, 1, red[2])      # accent stripe
	Px.rect(wl, 6, 112, 100, 1, red[1])
	_glass(wl, 17, 119, 9, 13, 5, 1.0, seed + 6)   # glazed entrance
	Px.rect(wl, 14, 115, 15, 2, red[2])
	Px.rect(wl, 14, 116, 15, 1, red[1])
	for lx in [34, 47]:
		Px.rect(wl, lx, 118, 10, 9, P.METAL[2])
		for ly in range(119, 126, 2):
			Px.rect(wl, lx + 1, ly, 8, 1, P.METAL[3])
	Px.poly(wl, B._pv([64.5, 116, 69.5, 121, 64.5, 126, 59.5, 121]), P.ROOF[3])   # explosives placard
	Px.rect(wl, 64, 120, 2, 2, P.INK)
	_rollup(wl, 72, 117, 26, 16, red)        # leaf y 117..132
	B._stamp(im, wl)
	# green container beside the hall
	var ct := B._lay(im)
	Px.rect(ct, 108, 90, 22, 4, P.LEAF[3])
	Px.rect(ct, 108, 90, 22, 1, P.LEAF[4])
	Px.rect(ct, 108, 94, 22, 13, P.LEAF[2])
	for cx in range(110, 129, 2):
		Px.rect(ct, cx, 95, 1, 11, P.LEAF[1])
	Px.rect(ct, 108, 94, 1, 13, P.LEAF[3])
	Px.rect(ct, 108, 106, 22, 1, P.LEAF[0])
	Px.rect(ct, 113, 99, 9, 1, P.WOOL[3])
	Px.rect(ct, 113, 101, 5, 1, P.WOOL[3])
	B._stamp(im, ct)
	# ammo crates on a pallet
	var pl := B._lay(im)
	Px.rect(pl, 106, 132, 23, 3, P.PLANK[2])
	Px.rect(pl, 106, 132, 23, 1, P.PLANK[3])
	for px in [107, 116, 125]:
		Px.rect(pl, px, 134, 3, 1, P.PLANK[1])
	B._stamp(im, pl)
	_crate(im, 107, 123, 10, 9)
	_crate(im, 118, 123, 10, 9)
	_crate(im, 112, 114, 10, 9)
	return im

# --- Vehicle factory (4x4) -------------------------------------------------------------------------------
# Modern vehicle plant: a white barrel-vault assembly hall (arch ribs, two skylight strips, orange arch trim and a
# lunette window), a big door half slid open onto the lit line where an orange robot arm welds a teal truck
# body; a glass office block on the right and a finished orange-and-white truck parked in front of it.

static func _vehicle_factory(seed: int) -> Image:
	var rise: int = WORKSHOP_SPEC["vehicle_factory"][2]
	var im := B._canvas(4, 4, rise)          # 136 x 169, origin (68, 167)
	var o := B._origin(4, 4, rise)
	var org := _org()
	var teal: Array = P.CLOTH_TEAL
	_pole_steel(im, o, "vehicle_factory", 62)   # pole top (14, 30); its foot hides behind the vault (top y 60 here)
	# barrel vault: front arch base y 104, 18 px rise, 34 px deep; column-shaded. v0.2.3 review: the first cut
	# (faint ribs, a column of lit ridge panes up the middle, 50 px deep) read as a round tank at 1x, so the vault
	# is now low and wide (a roof, not a drum), the ribs are strong arches every 6 px (the hangar cue: they bow up
	# like the front arch, a tank's rings would sag) and the glazing is two unlit skylight strips running back
	# along the vault, not a stack of window panes.
	var vl := B._lay(im)
	var cx := 53.0
	for x in range(6, 101):
		var u := (x + 0.5 - cx) / 47.5
		var hg := 18.0 * sqrt(maxf(0.0, 1.0 - u * u))
		var sc: Color = P.WOOL[3] if u < -0.35 else (P.WOOL[2] if u < 0.3 else (P.GRAVEL[3] if u < 0.7 else P.GRAVEL[2]))
		var rk: Color = P.WOOL[1] if u < -0.35 else (P.GRAVEL[3] if u < 0.3 else (P.GRAVEL[2] if u < 0.7 else P.GRAVEL[1]))
		var yt := int(round(70.0 - hg))
		var yf := int(round(104.0 - hg))
		Px.rect(vl, x, yt, 1, yf - yt, sc)
		Px.put(vl, x, yt, rk)
		var sky := (x >= 27 and x <= 32) or (x >= 74 and x <= 79)
		if sky:
			var edge := x == 27 or x == 32 or x == 74 or x == 79
			Px.rect(vl, x, yt + 3, 1, yf - yt - 6, P.METAL[2] if edge else (P.ICE[2] if x == 28 or x == 75 else P.ICE[1]))
		for j in range(6, 34, 6):
			Px.put(vl, x, yf - j, P.METAL[2] if sky else rk)
		if yf < 104:
			Px.rect(vl, x, yf, 1, 104 - yf, P.WOOL[2])   # tympanum under the front arch
			Px.rect(vl, x, yf, 1, mini(2, 104 - yf), org[2])
	# lunette window in the tympanum: mullions every 6 px
	for x in range(16, 91):
		var v := (x + 0.5 - cx) / 37.5
		if absf(v) >= 1.0:
			continue
		var top := int(round(101.0 - 11.0 * sqrt(1.0 - v * v)))
		Px.put(vl, x, top - 1, P.METAL[2])
		Px.put(vl, x, 102, P.METAL[2])
		if (x - 16) % 6 == 5:
			Px.rect(vl, x, top, 1, 102 - top, P.METAL[2])
		elif Px.rand01((x - 16) / 6, seed, 53) < 0.5:
			Px.rect(vl, x, top, 1, 102 - top, P.FIRE[3])
			Px.rect(vl, x, 100, 1, 2, P.FIRE[2])
		else:
			Px.rect(vl, x, top, 1, 102 - top, P.ICE[1])
			Px.put(vl, x, top, P.ICE[2])
	B._stamp(im, vl)
	# office block (right): orange fascia, two glass floors, entrance under a canopy
	var ob := B._lay(im)
	_roof_flat(ob, 101, 98, 31, 9, org)      # y 98..106
	_wall(ob, 102, 107, 29, 34)              # y 107..140
	_glass(ob, 105, 110, 23, 8, 5, 0.5, seed + 21)
	_glass(ob, 105, 122, 23, 6, 5, 0.5, seed + 22)
	_glass(ob, 112, 133, 8, 6, 4, 1.0, seed + 23)
	Px.rect(ob, 109, 130, 14, 2, org[2])
	Px.rect(ob, 109, 131, 14, 1, org[1])
	B._stamp(im, ob)
	_hvac(im, 108, 99, 10, 6)
	# hall front: precast wall, door track, closed clad leaf, open bay onto the lit line, side glass and door
	var wl := B._lay(im)
	_wall(wl, 6, 104, 95, 53)                # y 104..156
	Px.rect(wl, 20, 108, 64, 2, P.METAL[3])
	Px.rect(wl, 20, 108, 64, 1, P.METAL[4])
	Px.rect(wl, 23, 111, 59, 45, P.METAL[2])
	_clad(wl, 24, 112, 29, 44)
	Px.rect(wl, 53, 112, 28, 44, P.GRAVEL[1])
	Px.rect(wl, 53, 112, 28, 1, P.INK_SOFT)
	Px.rect(wl, 54, 114, 26, 1, P.FIRE[3])
	for lx in range(55, 80, 5):
		Px.put(wl, lx, 114, P.FIRE[4])
	Px.rect(wl, 53, 150, 28, 6, P.GRAVEL[2])
	Px.rect(wl, 53, 150, 28, 1, P.GRAVEL[3])
	_glass(wl, 10, 113, 9, 18, 9, 0.6, seed + 2)
	_glass(wl, 11, 139, 6, 15, 6, 1.0, seed + 8)
	Px.rect(wl, 9, 135, 10, 2, org[2])
	Px.rect(wl, 9, 136, 10, 1, org[1])
	_glass(wl, 86, 113, 11, 18, 5, 0.5, seed + 3)
	Px.rect(wl, 86, 139, 11, 9, P.METAL[2])
	for ly in range(140, 147, 2):
		Px.rect(wl, 87, ly, 9, 1, P.METAL[3])
	B._stamp(im, wl)
	# half-built teal truck body on axle stands
	var hl := B._lay(im)
	Px.rect(hl, 60, 146, 2, 4, P.METAL[3])
	Px.rect(hl, 73, 146, 2, 4, P.METAL[3])
	B._box(hl, 57, 136, 21, 10, teal[3], teal[2], teal[1])
	B._box(hl, 57, 130, 8, 7, teal[3], teal[2], teal[1])
	Px.rect(hl, 59, 131, 4, 3, P.GRAVEL[1])
	Px.rect(hl, 66, 140, 10, 1, teal[1])
	B._stamp(im, hl)
	# orange robot arm welding the body
	var ar := B._lay(im)
	B._box(ar, 75, 147, 6, 3, org[3], org[2], org[1])
	Px.line(ar, 78, 147, 77, 126, org[2], 2)
	Px.line(ar, 77, 126, 71, 133, org[3], 2)
	Px.ellipse(ar, 77.5, 126.5, 1.8, 1.8, P.METAL[3])
	B._stamp(im, ar)
	Px.put(im, 70, 135, P.FIRE[4])
	Px.put(im, 69, 134, P.FIRE[3])
	Px.put(im, 71, 134, P.FIRE[3])
	Px.put(im, 68, 135, P.FIRE[2])
	# finished truck parked in front of the office: orange cab, white box with an orange stripe
	var tk := B._lay(im)
	B._box(tk, 108, 143, 23, 14, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	Px.rect(tk, 108, 149, 23, 2, org[2])
	Px.rect(tk, 108, 151, 23, 1, org[1])
	B._box(tk, 97, 147, 11, 11, org[3], org[2], org[1])
	Px.rect(tk, 99, 148, 6, 4, P.ICE[1])
	Px.rect(tk, 99, 148, 6, 1, P.ICE[2])
	Px.rect(tk, 96, 154, 2, 3, P.METAL[3])
	Px.rect(tk, 97, 157, 34, 2, P.METAL[1])
	B._stamp(im, tk)
	var wh := B._lay(im)
	for wx in [102.0, 116.0, 125.0]:
		Px.ellipse(wh, wx, 159.5, 3.2, 3.2, P.INK_SOFT)
		Px.ellipse(wh, wx, 159.5, 1.4, 1.4, P.METAL[2])
	B._stamp(im, wh)
	return im

# --- Depot (3x4, public only) ----------------------------------------------------------------------------
# Modern vehicle depot: a slim glass office tower (flag on its roof), a fuel island under a flat canopy with a
# red fascia and downlights, and in front a wide garage with an orange fascia, three orange roll-up bays (the
# middle one half up on a truck nose with its headlights on) and a striped apron.

static func _depot(seed: int) -> Image:
	var rise: int = WORKSHOP_SPEC["vehicle_depot"][2]
	var im := B._canvas(3, 4, rise)          # 104 x 165, origin (52, 163)
	var o := B._origin(3, 4, rise)
	var org := _org()
	var red: Array = P.CLOTH_RED
	# office tower (back left), flag pole standing on its roof
	var tw := B._lay(im)
	_roof_flat(tw, 8, 34, 25, 9, P.ROOF)     # y 34..42
	_wall(tw, 9, 43, 23, 56)                 # y 43..98
	for gy in [48, 62, 76]:
		_glass(tw, 12, gy, 17, 7, 4, 0.5, seed + gy)
	B._stamp(im, tw)
	_hvac(im, 24, 35, 7, 5)
	_pole_steel(im, o, "vehicle_depot", 38)  # pole top (19, 10)
	# fuel island: kerb, red pump, drums, steel posts and a flat canopy with a red fascia and downlights
	var ki := B._lay(im)
	B._box(ki, 54, 85, 40, 4, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	_hazard(ki, 54, 88, 40, 1)
	B._stamp(im, ki)
	var pu := B._lay(im)
	B._box(pu, 68, 70, 11, 16, red[3], red[2], red[1])
	Px.rect(pu, 70, 73, 7, 4, P.ICE[1])
	Px.rect(pu, 70, 73, 7, 1, P.ICE[2])
	Px.rect(pu, 70, 79, 7, 4, P.WOOL[2])
	Px.line(pu, 79, 76, 82, 84, P.INK_SOFT)
	B._stamp(im, pu)
	var dl := B._lay(im)
	_drum(dl, 38, 82, 6, 9, red)
	_drum(dl, 45, 83, 6, 9, red)
	B._stamp(im, dl)
	var cp := B._lay(im)
	B._post(cp, 58, 60, 3, 27, P.METAL)
	B._post(cp, 87, 60, 3, 27, P.METAL)
	_roof_flat(cp, 52, 52, 44, 8, red)       # y 52..59
	B._stamp(im, cp)
	for dx in range(56, 93, 6):
		Px.put(im, dx, 60, P.FIRE[4])
	# garage roof (orange fascia) with plant
	var gr := B._lay(im)
	_roof_flat(gr, 6, 94, 92, 16, org)       # y 94..109
	B._stamp(im, gr)
	_hvac(im, 40, 97, 10, 7)
	_hvac(im, 74, 97, 10, 7)
	# apron slab, hazard strips at each bay
	var ap := B._lay(im)
	Px.rect(ap, 6, 150, 92, 9, P.WOOL[2])
	Px.rect(ap, 6, 158, 92, 1, P.GRAVEL[3])
	for bx in [12, 40, 68]:
		_hazard(ap, bx, 152, 22, 2)
	for lx in [37, 65]:
		Px.rect(ap, lx, 151, 1, 7, P.GRAVEL[2])
	B._stamp(im, ap)
	# garage front: three bays, the middle one half up on a truck nose
	var wl := B._lay(im)
	_wall(wl, 6, 110, 92, 40)                # y 110..149
	var n := 0
	for bx in [12, 40, 68]:
		n += 1
		Px.rect(wl, bx + 8, 112, 6, 4, P.BRASS[3])
		for d in n:
			Px.put(wl, bx + 9 + d * 2, 113, P.INK)
	_rollup(wl, 12, 121, 22, 28, org)
	_rollup(wl, 68, 121, 22, 28, org)
	Px.rect(wl, 39, 118, 24, 31, P.METAL[2])
	Px.rect(wl, 40, 133, 22, 15, P.GRAVEL[1])
	Px.rect(wl, 40, 133, 22, 1, P.FIRE[2])
	_rollup(wl, 40, 121, 22, 12, org)        # leaf y 121..132
	B._box(wl, 43, 134, 16, 11, org[3], org[2], org[1])
	Px.rect(wl, 45, 134, 12, 2, P.ICE[1])
	Px.rect(wl, 46, 138, 10, 4, P.METAL[2])
	Px.rect(wl, 46, 139, 10, 1, P.METAL[1])
	Px.rect(wl, 46, 141, 10, 1, P.METAL[1])
	Px.rect(wl, 44, 139, 2, 2, P.FIRE[4])
	Px.rect(wl, 56, 139, 2, 2, P.FIRE[4])
	Px.rect(wl, 42, 145, 18, 1, P.METAL[3])
	Px.rect(wl, 44, 146, 4, 2, P.INK_SOFT)
	Px.rect(wl, 54, 146, 4, 2, P.INK_SOFT)
	B._stamp(im, wl)
	return im
