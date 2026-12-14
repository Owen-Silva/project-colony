extends RefCounted
## Stage 3 art (lane s3view): resource icons, build-menu icons for the industry kinds, ore deposit
## decals and industry effects. Naming contract (other code uses these exact names):
##   icon/coal, icon/iron ore, icon/iron, icon/parts        16x16, origin (8, 8)   (Defs.RES_NAMES)
##   icon/<kind> for every Defs.BUILD_ORDER_S3 kind          16x16, origin (8, 8)
##   deposit/iron/0..3, deposit/coal/0..3                   32x32, origin (16, 16) = tile centre
##   fx/fire          anim 18x26, 8 frames, origin = base centre (burning building)
##   fx/fire_smoke    anim 14x28, 8 frames, origin = base centre (dark smoke over a fire)
##   fx/gen_smoke     anim 10x24, 8 frames, origin = stack-top centre (generator smokestack)
##   fx/smelter_sparks anim 14x12, 6 frames, origin = burst centre
##   fx/wear          12x12 badge, origin = centre (over a worn building)
## Same rules as icons.gd: palette colours only, one INK outline per silhouette, INK_SOFT seams
## between parts, light from the top-left. Icons use fixed shapes; deposits/fx follow the art seed.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const I = preload("res://game/art/recipes/icons.gd")

const N := 16
const ORIGIN := Vector2i(8, 8)
const DEPOSIT := 32
const DEPOSIT_ORIGIN := Vector2i(16, 16)
const DEPOSIT_VARIANTS := 4

static func build(s, seed: int) -> void:
	# resources
	s.add("icon/coal", _ink(_coal_icon()), ORIGIN)
	s.add("icon/iron ore", _ink(_ore_icon()), ORIGIN)
	s.add("icon/iron", _ink(_iron_icon()), ORIGIN)
	s.add("icon/parts", _ink(_parts_icon()), ORIGIN)
	# build menu
	s.add("icon/research_hut", _ink(_research_hut()), ORIGIN)
	s.add("icon/mine", _ink(_mine()), ORIGIN)
	s.add("icon/smelter", _ink(_smelter()), ORIGIN)
	s.add("icon/machine_shop", _ink(_machine_shop()), ORIGIN)
	s.add("icon/coal_generator", _ink(_coal_generator()), ORIGIN)
	s.add("icon/wind_turbine", _ink(_wind_turbine()), ORIGIN)
	s.add("icon/power_pole", _ink(_power_pole()), ORIGIN)
	s.add("icon/well", _ink(_well()), ORIGIN)
	# ore deposits
	for v in DEPOSIT_VARIANTS:
		s.add("deposit/iron/%d" % v, _deposit(true, seed, v), DEPOSIT_ORIGIN)
		s.add("deposit/coal/%d" % v, _deposit(false, seed, v), DEPOSIT_ORIGIN)
	# effects
	s.add_anim("fx/fire", _fire_frames(seed), 10.0, true, Vector2i(9, 25))
	s.add_anim("fx/fire_smoke", _smoke_frames(14, 28, _smoke_dark(), P.INK, 2.4, 5.0, 0.92, seed + 3),
		8.0, true, Vector2i(7, 27))
	s.add_anim("fx/gen_smoke", _smoke_frames(10, 24, _smoke_light(), P.WOOL[0], 1.6, 3.6, 0.95, seed + 5),
		8.0, true, Vector2i(5, 23))
	s.add_anim("fx/smelter_sparks", _spark_frames(seed), 12.0, true, Vector2i(7, 6))
	s.add("fx/wear", _wear_badge(), Vector2i(6, 6))

# --- Ramps (palette colours only) --------------------------------------------------------------------

## Coal: glossy black-purple, cool grey-blue top facets.
static func _coal() -> Array:
	return [P.STALKER[0], P.STALKER[1], P.MOUNTAIN[1], P.STALKER[2], P.MOUNTAIN[3]]

## Iron ore: dark plum-brown rock going rust red to orange on the lit facets (flecks of LEAF_AUTUMN[3]).
static func _rust() -> Array:
	return [P.MOUNTAIN[0], P.ROOF[0], P.LEAF_AUTUMN[1], P.LEAF_AUTUMN[2]]

static func _smoke_dark() -> Array:
	return [P.STALKER[1], P.MOUNTAIN[1], P.MOUNTAIN[2], P.MOUNTAIN[3]]

static func _smoke_light() -> Array:
	return [P.WOOL[1], P.WOOL[2], P.WOOL[3], P.WHITE]   # v0.2.3: clean white steam (modern stacks)

# --- Helpers -----------------------------------------------------------------------------------------

static func _ink(im: Image) -> Image:
	_outline(im, P.INK)
	return im

## Px.outline (4-neighbour, alpha > 0.5) on the raw RGBA8 bytes: same pixels, several times faster,
## which keeps this recipe inside its build-time budget.
static func _outline(im: Image, ink: Color) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var d := im.get_data()
	var out := d.duplicate()
	var row := w * 4
	var r8 := ink.r8
	var g8 := ink.g8
	var b8 := ink.b8
	var a8 := ink.a8
	for y in h:
		for x in w:
			var i := (y * w + x) * 4
			if d[i + 3] > 127:
				continue
			if (x > 0 and d[i - 1] > 127) or (x < w - 1 and d[i + 7] > 127) \
					or (y > 0 and d[i - row + 3] > 127) or (y < h - 1 and d[i + row + 3] > 127):
				out[i] = r8
				out[i + 1] = g8
				out[i + 2] = b8
				out[i + 3] = a8
	im.set_data(w, h, false, Image.FORMAT_RGBA8, out)

## Multiply every pixel's alpha by `k` (on the bytes).
static func _fade(im: Image, k: float) -> void:
	var d := im.get_data()
	for i in range(3, d.size(), 4):
		if d[i] > 0:
			d[i] = int(d[i] * k)
	im.set_data(im.get_width(), im.get_height(), false, Image.FORMAT_RGBA8, d)

## icons.gd's _layer for any image size: paste src over dst with INK_SOFT seams where they meet.
static func _layer(dst: Image, src: Image) -> void:
	var u := src.get_used_rect().grow(1).intersection(Rect2i(Vector2i.ZERO, dst.get_size()))
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var c := src.get_pixel(x, y)
			if c.a > 0.5:
				dst.set_pixel(x, y, c)
			elif dst.get_pixel(x, y).a > 0.5 and (Px.get_a(src, x - 1, y) > 0.5 \
					or Px.get_a(src, x + 1, y) > 0.5 or Px.get_a(src, x, y - 1) > 0.5 \
					or Px.get_a(src, x, y + 1) > 0.5):
				dst.set_pixel(x, y, P.INK_SOFT)

## Tone index for a surface normal under the shared top-left light (same curve as Px.shaded_ellipse).
static func _tone(n: Vector3, lo: int, hi: int) -> int:
	var s := clampf((n.normalized().dot(Px.LIGHT.normalized()) + 0.15) / 1.15, 0.0, 0.999)
	return clampi(lo + int(s * (hi - lo + 1)), lo, hi)

## One faceted lump (coal, ore): an irregular polygon round (cx, cy), squashed a little in y (it lies
## on the ground). Each pixel takes the tone of its facet: the flat top near the middle, else the
## slope of its nearest edge. `glints` bright pixels go on the best-lit slope.
static func _chunk(w: int, h: int, cx: float, cy: float, r: float, ramp: Array, lo: int, hi: int,
		rg: RandomNumberGenerator, glint: Color, glints: int = 1, corners: int = 6, squash: float = 0.8) -> Image:
	var im := Px.img(w, h)
	var pts := PackedVector2Array()
	var a0 := rg.randf() * TAU
	for i in corners:
		var a := a0 + (i + rg.randf_range(-0.22, 0.22)) * TAU / corners
		var rr := r * rg.randf_range(0.82, 1.08)
		pts.append(Vector2(cx + cos(a) * rr, cy + sin(a) * rr * squash))
	Px.poly(im, pts, ramp[hi])
	var top := Vector3(-0.12, -0.2, 1.0)
	var ea: Array[Vector2] = []
	var ee: Array[Vector2] = []
	var einv: Array[float] = []
	var en: Array[Vector2] = []
	var tones: Array[Color] = []
	for i in corners:
		var a := pts[i]
		var e := pts[(i + 1) % corners] - a
		var nrm := Vector2(e.y, -e.x).normalized()
		if nrm.dot((a + e * 0.5) - Vector2(cx, cy)) < 0.0:
			nrm = -nrm
		ea.append(a)
		ee.append(e)
		einv.append(1.0 / maxf(e.length_squared(), 0.001))
		en.append(nrm)
		tones.append(ramp[_tone(Vector3(nrm.x, nrm.y, 0.85), lo, hi)])
	var top_c: Color = ramp[_tone(top, lo, hi)]
	var inner := r * 0.42
	var inner2 := inner * inner
	var best := -INF
	var best_p := Vector2i(-1, -1)
	var u := im.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			if im.get_pixel(x, y).a < 0.5:
				continue
			var p := Vector2(x + 0.5, y + 0.5)
			var dmin := INF
			var k := 0
			for i in corners:
				var q := p - ea[i]
				var t := clampf(q.dot(ee[i]) * einv[i], 0.0, 1.0)
				var d := (q - ee[i] * t).length_squared()
				if d < dmin:
					dmin = d
					k = i
			if dmin > inner2:
				im.set_pixel(x, y, top_c)
			else:
				im.set_pixel(x, y, tones[k])
				if dmin >= 0.36:
					var score := -(en[k].x + en[k].y) - sqrt(dmin) * 0.15
					if score > best:
						best = score
						best_p = Vector2i(x, y)
	if best_p.x >= 0:
		Px.put(im, best_p.x, best_p.y, glint)
		if glints > 1:
			Px.tint(im, best_p.x + 1, best_p.y + 1, glint.lerp(ramp[hi], 0.5))
	return im

## A gear (teeth on a ring, round hole) shaded with `ramp` lo..hi.
static func _gear(w: int, h: int, cx: float, cy: float, rb: float, rt: float, teeth: int, hole: float,
		ramp: Array, lo: int, hi: int, turn: float = 0.0) -> Image:
	var im := Px.img(w, h)
	for y in h:
		for x in w:
			var dx := x + 0.5 - cx
			var dy := y + 0.5 - cy
			var d := sqrt(dx * dx + dy * dy)
			if d < hole:
				continue
			var tooth := fposmod(atan2(dy, dx) / TAU * teeth + turn, 1.0) < 0.5
			if d <= rb or (d <= rt and tooth):
				im.set_pixel(x, y, ramp[hi])
	I._shade(im, ramp, lo, hi, 0.6)
	return im

static func _rect_layer(w: int, h: int, x: int, y: int, rw: int, rh: int, c: Color) -> Image:
	var im := Px.img(w, h)
	Px.rect(im, x, y, rw, rh, c)
	return im

# --- Resource icons ----------------------------------------------------------------------------------

## Coal: three glossy black-purple lumps with cold glints (stone = blue-grey, lighter, matte).
static func _coal_icon() -> Image:
	var im := Px.img(N, N)
	var rg := Px.rng(4101, 0)
	_layer(im, _chunk(N, N, 6.5, 6.0, 5.6, _coal(), 1, 4, rg, P.ICE[2], 2, 6, 0.9))
	_layer(im, _chunk(N, N, 4.5, 11.5, 3.6, _coal(), 1, 4, rg, P.ICE[1], 1, 5, 0.9))
	_layer(im, _chunk(N, N, 10.5, 10.5, 4.4, _coal(), 1, 4, rg, P.ICE[2], 2, 6, 0.9))
	return im

## Iron ore: dark red rock lumps (same look as the deposits) with orange rust flecks and silver glints.
static func _ore_icon() -> Image:
	var im := Px.img(N, N)
	var rg := Px.rng(4102, 1)
	var big := _chunk(N, N, 7.5, 6.5, 6.0, _rust(), 0, 3, rg, P.METAL[4], 2, 6, 0.9)
	for q in [[4, 7], [8, 4], [9, 8], [6, 9], [11, 5]]:
		Px.tint(big, q[0], q[1], P.LEAF_AUTUMN[3])
	_layer(im, big)
	var small := _chunk(N, N, 11.0, 11.5, 3.6, _rust(), 0, 3, rg, P.METAL[4], 1, 5, 0.9)
	Px.tint(small, 11, 12, P.LEAF_AUTUMN[3])
	_layer(im, small)
	var tiny := _chunk(N, N, 4.0, 12.5, 2.6, _rust(), 0, 3, rg, P.METAL[3], 1, 5, 0.9)
	_layer(im, tiny)
	return im

## One ingot, 6 px tall: lit top face (2 rows), a front face that widens to the bottom, dark right end
## and a white streak of shine (cut stone is pale and square; iron is dark steel and shiny).
static func _ingot(x0: int, y0: int, w: int) -> Image:
	var im := Px.img(N, N)
	Px.rect(im, x0 + 2, y0, w - 4, 1, P.METAL[4])
	Px.rect(im, x0 + 1, y0 + 1, w - 2, 1, P.METAL[3])
	Px.poly(im, I._pts([x0 + 1, y0 + 2, x0 + w - 1, y0 + 2, x0 + w, y0 + 6, x0, y0 + 6]), P.METAL[1])
	Px.rect(im, x0 + 1, y0 + 2, w - 3, 1, P.METAL[2])
	Px.rect(im, x0 + w - 2, y0 + 1, 1, 5, P.METAL[0])
	Px.rect(im, x0 + w - 1, y0 + 3, 1, 3, P.METAL[0])
	Px.rect(im, x0 + 2, y0 + 3, 3, 1, P.WHITE)
	Px.put(im, x0 + 2, y0 + 4, P.METAL[3])
	return im

## Iron: two stacked steel ingots.
static func _iron_icon() -> Image:
	var im := Px.img(N, N)
	_layer(im, _ingot(4, 2, 11))
	_layer(im, _ingot(1, 8, 12))
	return im

## Parts: a steel gear and a brass bolt.
static func _parts_icon() -> Image:
	var im := Px.img(N, N)
	_layer(im, _gear(N, N, 6.5, 6.5, 3.9, 5.5, 8, 1.6, P.METAL, 1, 4, 0.1))
	var bolt := Px.img(N, N)
	Px.rect(bolt, 10, 8, 5, 2, P.BRASS[3])
	Px.rect(bolt, 10, 8, 5, 1, P.BRASS[4])
	Px.rect(bolt, 14, 8, 1, 2, P.BRASS[1])
	Px.rect(bolt, 11, 10, 3, 5, P.BRASS[2])
	Px.rect(bolt, 13, 10, 1, 5, P.BRASS[1])
	for y in [11, 13]:
		Px.rect(bolt, 11, y, 3, 1, P.BRASS[1])
	Px.put(bolt, 11, 10, P.BRASS[3])
	_layer(im, bolt)
	return im

# --- Build-menu icons --------------------------------------------------------------------------------

## Research hut: plank hut under a blue observatory dome, brass telescope out of the slit.
static func _research_hut() -> Image:
	var im := Px.img(N, N)
	var walls := Px.img(N, N)
	Px.rect(walls, 2, 9, 12, 6, P.PLANK[2])
	Px.rect(walls, 11, 9, 3, 6, P.PLANK[1])
	Px.rect(walls, 2, 14, 12, 1, P.PLANK[0])
	Px.rect(walls, 4, 10, 1, 4, P.PLANK[1])
	Px.rect(walls, 6, 11, 3, 4, P.WOOD[1])
	Px.put(walls, 8, 13, P.BRASS[3])
	Px.rect(walls, 10, 11, 2, 2, P.FIRE[3])
	_layer(im, walls)
	var dome := Px.img(N, N)
	Px.shaded_ellipse(dome, 7.5, 9.0, 6.0, 6.0, P.WATER, 0, 4)
	dome.fill_rect(Rect2i(0, 9, N, N - 9), Color(0, 0, 0, 0))
	Px.rect(dome, 2, 8, 12, 1, P.WATER[0])
	Px.rect(dome, 7, 3, 1, 5, P.INK_SOFT)
	_layer(im, dome)
	var tel := Px.img(N, N)
	Px.line(tel, 8, 6, 12, 2, P.BRASS[2], 2)
	Px.line(tel, 9, 6, 13, 2, P.BRASS[1])
	Px.line(tel, 8, 5, 11, 2, P.BRASS[3])
	Px.rect(tel, 12, 1, 2, 2, P.BRASS[4])
	_layer(im, tel)
	return im

## Mine: rocky hill with a timbered adit, an ore cart rolling out of it.
static func _mine() -> Image:
	var im := Px.img(N, N)
	var hill := I._poly_layer([0.5, 15, 1.5, 8, 5, 3, 10, 1.5, 13.5, 4.5, 15.5, 10, 15.5, 15], P.MOUNTAIN[2])
	I._shade(hill, P.MOUNTAIN, 1, 4)
	Px.line(hill, 11, 4, 12, 7, P.MOUNTAIN[1])
	Px.line(hill, 3, 8, 4, 6, P.MOUNTAIN[1])
	Px.rect(hill, 5, 9, 5, 6, P.INK_SOFT)
	Px.rect(hill, 6, 10, 3, 5, P.INK)
	_layer(im, hill)
	var frame := Px.img(N, N)
	Px.rect(frame, 3, 7, 9, 2, P.WOOD[3])
	Px.rect(frame, 3, 7, 9, 1, P.WOOD[4])
	Px.rect(frame, 3, 9, 2, 6, P.WOOD[2])
	Px.rect(frame, 10, 9, 2, 6, P.WOOD[1])
	_layer(im, frame)
	var cart := Px.img(N, N)
	Px.rect(cart, 8, 11, 7, 3, P.METAL[2])
	Px.rect(cart, 8, 11, 7, 1, P.METAL[3])
	Px.rect(cart, 13, 12, 2, 2, P.METAL[1])
	for q in [[9, 10, P.LEAF_AUTUMN[2]], [10, 10, P.LEAF_AUTUMN[3]], [11, 9, P.LEAF_AUTUMN[2]], [12, 10, P.STALKER[2]], [13, 10, P.LEAF_AUTUMN[1]]]:
		Px.put(cart, q[0], q[1], q[2])
	Px.rect(cart, 9, 14, 2, 1, P.INK_SOFT)
	Px.rect(cart, 12, 14, 2, 1, P.INK_SOFT)
	_layer(im, cart)
	return im

## Smelter: squat clay-brick furnace with a glowing mouth and a stone chimney.
static func _smelter() -> Image:
	var im := Px.img(N, N)
	var ch := Px.img(N, N)
	Px.rect(ch, 9, 1, 4, 6, P.STONE[2])
	Px.rect(ch, 9, 1, 4, 1, P.STONE[4])
	Px.rect(ch, 9, 2, 1, 5, P.STONE[3])
	Px.rect(ch, 12, 2, 1, 5, P.STONE[1])
	_layer(im, ch)
	var body := I._poly_layer([1.5, 15, 3.5, 6, 12.5, 6, 14.5, 15], P.DIRT[2])
	for y in range(6, 15):
		for x in N:
			if body.get_pixel(x, y).a < 0.5:
				continue
			var row := (y - 6) / 3
			var joint := (y - 6) % 3 == 2 or (x + row * 2) % 5 == 0 and (y - 6) % 3 != 2
			if joint:
				body.set_pixel(x, y, P.DIRT[1])
	Px.edge_light(body, P.DIRT[3], P.DIRT[0])
	Px.rect(body, 4, 6, 8, 1, P.DIRT[3])
	_layer(im, body)
	var mouth := Px.img(N, N)
	Px.rect(mouth, 5, 10, 6, 5, P.FIRE[1])
	Px.rect(mouth, 6, 11, 4, 4, P.FIRE[2])
	Px.rect(mouth, 7, 12, 2, 3, P.FIRE[3])
	Px.rect(mouth, 7, 13, 2, 2, P.FIRE[4])
	Px.rect(mouth, 4, 9, 8, 1, P.STONE[3])
	_layer(im, mouth)
	return im

## Machine shop: plank workshop under a saw-tooth glazed roof, a big brass cog on the front.
static func _machine_shop() -> Image:
	var im := Px.img(N, N)
	var walls := Px.img(N, N)
	Px.rect(walls, 1, 8, 14, 7, P.PLANK[2])
	Px.rect(walls, 12, 8, 3, 7, P.PLANK[1])
	Px.rect(walls, 1, 14, 14, 1, P.PLANK[0])
	Px.rect(walls, 2, 10, 2, 2, P.FIRE[3])
	_layer(im, walls)
	for t in [[1, 5], [6, 5], [11, 4]]:
		var x0: int = t[0]
		var w: int = t[1]
		var roof := I._poly_layer([x0, 8.5, x0, 3, x0 + w, 8.5], P.METAL[2])
		Px.edge_light(roof, P.METAL[3], P.METAL[1])
		Px.rect(roof, x0, 4, 1, 4, P.WATER[3])
		Px.put(roof, x0, 4, P.WATER[4])
		_layer(im, roof)
	_layer(im, _gear(N, N, 8.0, 11.5, 2.2, 3.4, 7, 0.9, P.BRASS, 1, 4, 0.05))
	return im

## Coal generator: riveted steel box with a pressure gauge and a fire slit, tall brick smokestack.
static func _coal_generator() -> Image:
	var im := Px.img(N, N)
	var stack := Px.img(N, N)
	Px.rect(stack, 11, 1, 3, 14, P.ROOF[1])
	Px.rect(stack, 11, 1, 1, 14, P.ROOF[2])
	for y in [4, 7, 10]:
		Px.rect(stack, 11, y, 3, 1, P.ROOF[0])
	Px.rect(stack, 10, 1, 5, 2, P.METAL[1])
	Px.rect(stack, 10, 1, 5, 1, P.METAL[2])
	_layer(im, stack)
	var body := Px.img(N, N)
	Px.rect(body, 1, 7, 10, 8, P.METAL[2])
	Px.rect(body, 1, 7, 10, 1, P.METAL[3])
	Px.rect(body, 9, 8, 2, 7, P.METAL[1])
	Px.rect(body, 1, 14, 10, 1, P.METAL[1])
	for q in [[2, 8], [8, 8]]:
		Px.put(body, q[0], q[1], P.METAL[4])
	Px.rect(body, 2, 12, 5, 1, P.FIRE[3])
	Px.put(body, 3, 12, P.FIRE[4])
	_layer(im, body)
	var gauge := Px.img(N, N)
	Px.ellipse(gauge, 6.0, 9.5, 2.5, 2.5, P.BRASS[2])
	Px.ellipse(gauge, 6.0, 9.5, 1.6, 1.6, P.CANVAS[3])
	Px.put(gauge, 6, 9, P.CLOTH_RED[2])
	Px.put(gauge, 7, 8, P.CLOTH_RED[2])
	_layer(im, gauge)
	return im

## A tapered blade from the hub out to `len` px at angle `deg`.
static func _blade(hub: Vector2, deg: float, length: float) -> Image:
	var d := Vector2.from_angle(deg_to_rad(deg))
	var side := Vector2(-d.y, d.x)
	var a := hub + side * 1.9
	var b := hub + d * length + side * 0.9
	var c := hub + d * length - side * 0.7
	var e := hub - side * 1.2
	var im := Px.img(N, N)
	Px.poly(im, PackedVector2Array([a, b, c, e]), P.CANVAS[3])
	Px.edge_light(im, P.WHITE, P.CANVAS[1])
	return im

## Wind turbine: white tapered tower, three long blades round a steel hub.
static func _wind_turbine() -> Image:
	var im := Px.img(N, N)
	var tower := I._poly_layer([5.5, 15, 7, 7, 10, 7, 11.5, 15], P.CANVAS[2])
	Px.edge_light(tower, P.CANVAS[3], P.CANVAS[1])
	Px.rect(tower, 8, 10, 1, 1, P.CANVAS[1])
	Px.rect(tower, 4, 14, 9, 1, P.STONE[2])
	_layer(im, tower)
	var hub := Vector2(8.5, 7.5)
	for deg in [-72.0, 48.0, 168.0]:
		_layer(im, _blade(hub, deg, 6.4))
	var h := Px.img(N, N)
	Px.rect(h, 7, 6, 3, 3, P.METAL[2])
	Px.put(h, 7, 6, P.METAL[3])
	Px.put(h, 8, 7, P.CLOTH_RED[2])
	_layer(im, h)
	return im

## Power pole: wooden pole and crossarm, glass insulators, two braces.
static func _power_pole() -> Image:
	var im := Px.img(N, N)
	var pole := Px.img(N, N)
	Px.rect(pole, 7, 2, 2, 13, P.WOOD[2])
	Px.rect(pole, 7, 2, 1, 13, P.WOOD[3])
	Px.rect(pole, 5, 14, 6, 1, P.DIRT[2])
	_layer(im, pole)
	var arm := Px.img(N, N)
	Px.rect(arm, 1, 4, 14, 2, P.WOOD[3])
	Px.rect(arm, 1, 4, 14, 1, P.WOOD[4])
	Px.rect(arm, 1, 5, 14, 1, P.WOOD[2])
	Px.line(arm, 4, 6, 6, 8, P.WOOD[1])
	Px.line(arm, 11, 6, 9, 8, P.WOOD[1])
	_layer(im, arm)
	for x in [2, 13]:
		_layer(im, _rect_layer(N, N, x, 2, 1, 2, P.WATER[3]))
	var mid := _rect_layer(N, N, 7, 1, 2, 1, P.WATER[3])
	Px.put(mid, 7, 1, P.WATER[4])
	_layer(im, mid)
	return im

## Well: round stone well with water in it, a small red roof on two posts, a bucket on a rope.
static func _well() -> Image:
	var im := Px.img(N, N)
	var posts := Px.img(N, N)
	Px.rect(posts, 3, 4, 1, 6, P.WOOD[2])
	Px.rect(posts, 12, 4, 1, 6, P.WOOD[1])
	Px.rect(posts, 3, 6, 10, 1, P.WOOD[3])
	Px.put(posts, 8, 7, P.ROPE[1])
	_layer(im, posts)
	var bucket := _rect_layer(N, N, 7, 8, 3, 2, P.PLANK[2])
	Px.rect(bucket, 7, 8, 3, 1, P.METAL[2])
	_layer(im, bucket)
	var base := Px.img(N, N)
	Px.rect(base, 2, 10, 12, 5, P.STONE[2])
	Px.rect(base, 2, 10, 12, 1, P.STONE[4])
	Px.rect(base, 4, 10, 8, 1, P.WATER[2])
	Px.rect(base, 2, 12, 12, 1, P.STONE[1])
	for x in [5, 9, 13]:
		Px.put(base, x - 2, 11, P.STONE[1])
		Px.put(base, x, 13, P.STONE[1])
	Px.rect(base, 2, 11, 1, 4, P.STONE[3])
	Px.rect(base, 12, 11, 2, 4, P.STONE[1])
	_layer(im, base)
	var roof := I._poly_layer([1, 5.5, 8, 0.5, 15, 5.5], P.ROOF[2])
	Px.edge_light(roof, P.ROOF[3], Color(0, 0, 0, 0))
	Px.rect(roof, 1, 5, 14, 1, P.ROOF[1])
	_layer(im, roof)
	return im

# --- Ore deposits ------------------------------------------------------------------------------------

## A tight cluster of faceted lumps in one tile: one big lump with 2-4 smaller ones leaning on it,
## a translucent stained patch of ground under them and a soft shadow per lump. Kept >= 3 px off the
## tile edges so neighbouring deposit tiles never line up into a grid; each lump INK-outlined.
static func _deposit(iron: bool, seed: int, v: int) -> Image:
	var rg := Px.rng(seed + (7301 if iron else 7302), v)
	var ramp: Array = _rust() if iron else _coal()
	var lo := 0 if iron else 1
	var hi := 3 if iron else 4
	var glint: Color = P.METAL[4] if iron else P.ICE[2]
	var chunks: Array = []
	var mx := 16.0 + rg.randf_range(-2.5, 2.5)
	var my := 15.5 + rg.randf_range(-1.5, 2.0)
	var mr := rg.randf_range(5.6, 7.0)
	chunks.append([mx, my, mr])
	var n := 2 + (v + rg.randi_range(0, 2)) % 3
	var a0 := rg.randf() * TAU
	for i in n:
		var a := a0 + i * TAU / n + rg.randf_range(-0.35, 0.35)
		var r := rg.randf_range(2.6, 4.2)
		var dist := mr * 0.75 + r * 0.55
		var cx := clampf(mx + cos(a) * dist, 4.0 + r, 28.0 - r)
		var cy := clampf(my + 1.0 + sin(a) * dist * 0.75, 4.0 + r, 27.0 - r)
		chunks.append([cx, cy, r])
	chunks.sort_custom(func(p, q): return p[1] < q[1])
	var im := Px.img(DEPOSIT, DEPOSIT)
	for c in chunks:
		var r: float = c[2]
		var lump := _chunk(DEPOSIT, DEPOSIT, c[0], c[1], r, ramp, lo, hi, rg, glint, 2 if r > 4.0 else 1,
			6 if r > 4.0 else 5)
		if iron:
			for k in (3 if r > 4.0 else 1):
				Px.tint(lump, roundi(c[0] + rg.randf_range(-0.5, 0.5) * r), roundi(c[1] + rg.randf_range(-0.4, 0.4) * r),
					P.LEAF_AUTUMN[3])
		_layer(im, lump)
	# a couple of loose crumbs
	for k in 1 + v % 2:
		var a := rg.randf() * TAU
		var x := clampi(roundi(mx + cos(a) * (mr + 4.5)), 4, 26)
		var y := clampi(roundi(my + 1.0 + sin(a) * (mr + 3.5) * 0.75), 4, 26)
		if Px.get_a(im, x - 1, y) < 0.5 and Px.get_a(im, x + 2, y) < 0.5 and Px.get_a(im, x, y + 1) < 0.5:
			Px.rect(im, x, y, 2, 1, ramp[hi - 1])
			Px.put(im, x, y, ramp[hi])
	_outline(im, P.INK)
	var out := Px.img(DEPOSIT, DEPOSIT)
	# stained ground: ragged ellipse, translucent darkest ore tone
	var stain := Color(ramp[1] if iron else ramp[0], 0.26)
	var sx := mr + 7.0
	var sy := (mr + 7.0) * 0.62
	for y in range(maxi(3, floori(my + 1.5 - sy)), mini(DEPOSIT - 3, ceili(my + 1.5 + sy))):
		for x in range(maxi(3, floori(mx - sx)), mini(DEPOSIT - 3, ceili(mx + sx))):
			var dx := (x + 0.5 - mx) / sx
			var dy := (y + 0.5 - my - 1.5) / sy
			var e := dx * dx + dy * dy
			if e < 0.6 or (e < 1.0 and Px.rand01(x, y, seed + v * 13 + (1 if iron else 2)) > 0.45 + (e - 0.6)):
				out.set_pixel(x, y, stain)
	for c in chunks:
		var r: float = c[2]
		Px.ground_shadow(out, c[0] + 1.0, c[1] + r * 0.65, r + 1.5, maxf(r * 0.45, 1.5))
	Px.paste(out, im, 0, 0)
	return out

# --- Effects -----------------------------------------------------------------------------------------

## Big wild fire over a burning building: three ragged tongues of different heights flickering out
## of phase, noise-torn tips, embers. Dark red rim like the campfire's fx/flame, but wider and taller.
static func _fire_frames(seed: int) -> Array:
	var w := 18
	var h := 26
	var tongues := [[5.0, 0.66, 0.0, 3.4], [9.0, 1.0, 2.1, 4.4], [13.0, 0.78, 4.2, 3.6]]
	# noise field sampled at (x, y + 4 f): one table for all frames (the period 32 = 8 frames x 4 loops)
	var nz := PackedFloat32Array()
	nz.resize(w * (h + 32))
	for y in h + 32:
		for x in w:
			nz[y * w + x] = Px.noise(x * 1.0, y * 1.0, seed + 91, 4.0, 32)
	var frames: Array = []
	for f in 8:
		var im := Px.img(w, h)
		var ph := TAU * f / 8.0
		for y in h:
			# per row and tongue: centre (with sway), half width, height fraction
			var rows: Array = []
			for t in tongues:
				var th: float = t[1] * (0.84 + 0.16 * sin(ph * 2.0 + t[2]))
				var hy := (h - 1.5 - y) / ((h - 2.5) * th)
				if hy < -0.06 or hy > 1.25:
					continue
				var sway := sin(ph + t[2] + hy * 3.0) * hy * 1.8
				var bw: float = t[3] * pow(clampf(1.0 - hy, 0.0, 1.0), 0.7) + 0.35
				rows.append(Vector3(t[0] + sway, bw, hy))
			if rows.is_empty():
				continue
			for x in w:
				var heat := -1.0
				var hh := 1.0
				for rv: Vector3 in rows:
					var v := (1.0 - absf(x + 0.5 - rv.x) / rv.y) * (1.25 - rv.z * 0.9) - rv.z * 0.25
					if v > heat:
						heat = v
						hh = rv.z
				if heat < -0.35:
					continue
				heat += (nz[((y + f * 4) % (h + 32)) * w + x] - 0.5) * (0.55 + hh * 0.9)
				var c := Color(0, 0, 0, 0)
				if heat > 0.95:
					c = P.FIRE[4]
				elif heat > 0.66:
					c = P.FIRE[3]
				elif heat > 0.38:
					c = P.FIRE[2]
				elif heat > 0.12:
					c = P.FIRE[1]
				if c.a > 0.0:
					im.set_pixel(x, y, c)
		_outline(im, P.FIRE[0])
		for e in 3:
			var ey := 16 - ((f + e * 3) * 3) % 17
			var ex: int = [3, 9, 15][e] + int(round(sin(f * 1.3 + e * 2.0)))
			if Px.get_a(im, ex, ey) < 0.5:
				Px.put(im, ex, ey, P.EMBER if e != 1 else P.FIRE[3])
		frames.append(im)
	return frames

## Rising puffs: 4 cel-shaded blobs per frame, born small at the base, growing and fading as they
## rise (they loop: a puff leaves at the top as the next one is born). Each puff is outlined in `ink`
## before its alpha is lowered, so the outline fades with it.
static func _smoke_frames(w: int, h: int, ramp: Array, ink: Color, r0: float, r1: float, a_max: float,
		seed: int) -> Array:
	var frames: Array = []
	var puffs := 4
	var rise := h - r1 - 3.0
	for f in 8:
		var im := Px.img(w, h)
		var order: Array = []
		for k in puffs:
			order.append(fposmod(f / 8.0 + float(k) / puffs, 1.0))
		order.sort()
		order.reverse()
		for t: float in order:
			var r := lerpf(r0, r1, t)
			var cy := h - 1.0 - r0 - t * rise
			var cx := w / 2.0 + sin(t * TAU * 0.9 + seed % 7) * (0.4 + t * 1.2)
			var alpha := clampf(0.35 + t / 0.3, 0.0, 1.0) * clampf((1.0 - t) / 0.6, 0.0, 1.0) * a_max
			if alpha < 0.05:
				continue
			var ox := floori(cx - r - 2.0)
			var oy := floori(cy - r * 1.1 - 2.0)
			var p := Px.img(ceili(r * 2.0) + 5, ceili(r * 2.0) + 5)
			var px := cx - ox
			var py := cy - oy
			Px.shaded_ellipse(p, px, py, r * 1.08, r * 0.85, ramp, 1, ramp.size() - 1)
			Px.shaded_ellipse(p, px - r * 0.55, py - r * 0.45, r * 0.6, r * 0.55, ramp, 1, ramp.size() - 1)
			Px.shaded_ellipse(p, px + r * 0.5, py - r * 0.35, r * 0.5, r * 0.5, ramp, 1, ramp.size() - 1)
			_outline(p, ink)
			_fade(p, alpha)
			Px.paste(im, p, ox, oy)
		frames.append(im)
	return frames

## Smelter sparks: a bright flash, then 9 sparks fly out (up-biased) under gravity, cooling from
## white-yellow to deep red, each with a 1 px trail. 6 frames (loop = a burst every half second).
static func _spark_frames(seed: int) -> Array:
	var w := 14
	var h := 12
	var c := Vector2(7.0, 6.0)
	var rg := Px.rng(seed + 811, 0)
	var sparks: Array = []
	for i in 9:
		var a := (i + rg.randf_range(-0.3, 0.3)) * TAU / 9.0
		var v := Vector2.from_angle(a) * rg.randf_range(1.1, 1.8) + Vector2(0, -0.5)
		sparks.append(v)
	var cols := [P.FIRE[4], P.FIRE[4], P.FIRE[3], P.FIRE[3], P.EMBER, P.FIRE[1]]
	var frames: Array = []
	for f in 6:
		var im := Px.img(w, h)
		if f == 0:
			Px.rect(im, 6, 5, 3, 3, P.FIRE[3])
			Px.put(im, 7, 4, P.FIRE[3]); Px.put(im, 7, 8, P.FIRE[3])
			Px.put(im, 5, 6, P.FIRE[3]); Px.put(im, 9, 6, P.FIRE[3])
			Px.put(im, 7, 6, P.WHITE)
			_outline(im, P.FIRE[1])
		else:
			for i in sparks.size():
				if f >= 4 and i % 2 == 1:
					continue
				var v: Vector2 = sparks[i]
				var p := c + v * f + Vector2(0, 0.22 * f * f)
				var q := c + v * (f - 0.7) + Vector2(0, 0.22 * (f - 0.7) * (f - 0.7))
				Px.put(im, roundi(q.x), roundi(q.y), P.FIRE[1] if f > 2 else P.FIRE[2])
				Px.put(im, roundi(p.x), roundi(p.y), cols[f])
		frames.append(im)
	return frames

## Wear badge: brass disc, steel wrench across it, a small crack in the lower right.
static func _wear_badge() -> Image:
	var im := Px.img(12, 12)
	Px.shaded_ellipse(im, 6.0, 6.0, 5.0, 5.0, P.BRASS, 1, 4)
	var wr := Px.img(12, 12)
	Px.line(wr, 2, 9, 6, 5, P.METAL[3], 2)
	Px.line(wr, 2, 9, 6, 5, P.METAL[2])
	Px.rect(wr, 6, 2, 4, 4, P.METAL[3])
	Px.rect(wr, 6, 2, 4, 1, P.METAL[4])
	Px.rect(wr, 9, 3, 1, 3, P.METAL[1])
	wr.fill_rect(Rect2i(8, 2, 1, 2), Color(0, 0, 0, 0))
	_layer(im, wr)
	for q in [[8, 7], [9, 8], [8, 9]]:
		Px.put(im, q[0], q[1], P.BRASS[0])
	_outline(im, P.INK)
	return im
