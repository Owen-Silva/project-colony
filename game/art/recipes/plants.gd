extends RefCounted
## Plants: trees (3 shapes x 2 seeded variants, each with a canopy ground shadow), stumps, the berry
## bush (with / without berries), boulders, crops, grass tufts and flowers. Our own designs in the
## house style: chunky clumps, light from the top-left, 3-4 cel tones per material, warm highlights
## and cool shadows, ONE INK outline per sprite.
## Swaying sprites (tree/*, tuft/*, flower/*) keep SWAY_M fully clear px left and right of the
## outline: the sway shader shifts rows sideways by whole pixels.
## Origins: trees/stumps/bushes/boulders/tufts/flowers = base centre on the ground line;
## crops = bottom-centre of their 32x32 tile. "<name>.shadow" sprites share the object's origin.
## Derived colours (not in palette.gd): LEAF_SUN, a warmer yellow-green ramp for the tall tree,
## built between P.LEAF and P.GRASS.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const SWAY_M := 3
const CLEAR := Color(0, 0, 0, 0)
const LEAF_HI := [P.LEAF[2], P.LEAF[3], P.LEAF[4], P.GRASS[4]]
const PINE_HI := [P.PINE[0], P.PINE[1], P.PINE[2], P.PINE[3], P.PINE[4], P.LEAF[4]]
const LEAF_SUN := [Color("#1f3d3a"), Color("#2f6040"), Color("#4f8c45"), Color("#7fb64f"), Color("#c3dc70")]

# Canopy layouts, drawn in list order (back/top first, front/bottom last).
# [u, v, r]: u -1 left .. 1 right (canopy half-width), v -1 top .. 1 bottom (canopy half-height),
# r = clump radius as a fraction of the canopy half-width.
const BROAD := [
	[0.0, -0.70, 0.38], [-0.38, -0.55, 0.42], [0.36, -0.58, 0.40],
	[-0.64, -0.10, 0.40], [0.64, -0.06, 0.40], [0.0, -0.22, 0.48],
	[-0.40, 0.42, 0.44], [0.42, 0.46, 0.42], [0.0, 0.58, 0.40],
]
const TALL := [
	[0.0, -0.78, 0.55],
	[-0.42, -0.52, 0.55], [0.40, -0.48, 0.55],
	[0.0, -0.36, 0.62],
	[-0.50, -0.08, 0.58], [0.50, -0.04, 0.58],
	[0.0, 0.04, 0.62],
	[-0.38, 0.36, 0.60], [0.40, 0.40, 0.60],
	[0.0, 0.62, 0.55],
]

static func build(s, seed: int) -> void:
	for n in 6:
		var r := Px.rng(seed + 7001, n)
		var t: Dictionary
		match n % 3:
			0: t = _broadleaf(r, n / 3, seed * 31 + n)
			1: t = _pine(r, n / 3, seed * 31 + n)
			_: t = _tall(r, n / 3, seed * 31 + n)
		s.add("tree/%d" % n, t["img"], t["origin"])
		var sh := _shadow_sprite(t["sh"][0], t["sh"][1], t["sh"][2], 1.0)
		s.add("tree/%d.shadow" % n, sh["img"], sh["origin"])
	for n in 2:
		var st := _stump(n, seed + 300 + n)
		s.add("stump/%d" % n, st["img"], st["origin"])
		var sh := _shadow_sprite(9.0 + n, 4.0, 3.0, 0.5)
		s.add("stump/%d.shadow" % n, sh["img"], sh["origin"])
	var bb := _bush(seed + 400, true)
	s.add("bush/berries", bb["img"], bb["origin"])
	var bp := _bush(seed + 400, false)
	s.add("bush/picked", bp["img"], bp["origin"])
	for nm in ["bush/berries", "bush/picked"]:
		var sh := _shadow_sprite(13.0, 5.0, 3.0, 0.0)
		s.add(nm + ".shadow", sh["img"], sh["origin"])
	var bsz := [[12.0, 9.0], [9.0, 7.0], [14.0, 10.0]]
	for n in 3:
		var b := _boulder(n, seed + 500 + n, bsz[n][0], bsz[n][1])
		s.add("boulder/%d" % n, b["img"], b["origin"])
		var sh := _shadow_sprite(bsz[n][0] + 2.0, bsz[n][1] * 0.45 + 1.0, 3.0, 0.0)
		s.add("boulder/%d.shadow" % n, sh["img"], sh["origin"])
	var cy := _crop_young(seed + 600)
	s.add("crop/young", cy, Vector2i(16, cy.get_height() - 1))
	var cr := _crop_ripe(seed + 601)
	s.add("crop/ripe", cr, Vector2i(16, cr.get_height() - 1))
	for n in 4:
		var tf := _tuft(n, seed + 700 + n)
		s.add("tuft/%d" % n, tf["img"], tf["origin"])
	for n in 3:
		var fl := _flower(n, seed + 800 + n)
		s.add("flower/%d" % n, fl["img"], fl["origin"])

# --- Shared helpers -----------------------------------------------------------------------------

## Ramp tone for fractional index t (+ a light ordered dither on the seams).
static func _pick(ramp: Array, t: float, x: int, y: int, dz: float = 0.16) -> Color:
	return ramp[clampi(floori(t + (Px.bayer(x, y) - 0.5) * dz), 0, ramp.size() - 1)]

## Triangle wave 0..1, peaks at k + 0.5.
static func _tri(x: float) -> float:
	return 1.0 - absf(fposmod(x, 1.0) * 2.0 - 1.0)

## Leafy clump: pseudo-sphere lit from the top-left, quantised to `ramp` shifted by `bias` tone
## steps, with a scalloped rim (lobes ~`lobe` px). `flat` (alpha > 0) paints the silhouette in one
## colour instead; `only_over` limits painting to pixels that are already opaque (seams, crescents).
static func _clump(im: Image, cx: float, cy: float, rx: float, ry: float, ramp: Array, bias: float,
		sd: int, flat: Color = CLEAR, only_over: bool = false, lobe: float = 5.0, speck: float = 0.025) -> void:
	var l := Px.LIGHT.normalized()
	var big := maxf(rx, ry)
	var n_lobes := maxi(5, roundi(TAU * big / lobe))
	var ph := Px.rand01(sd, 3, 11) * TAU
	var depth := minf(2.0 / big, 0.25)
	var steps := float(ramp.size())
	var w := im.get_width()
	var h := im.get_height()
	for y in range(maxi(floori(cy - ry) - 1, 0), mini(ceili(cy + ry) + 1, h)):
		for x in range(maxi(floori(cx - rx) - 1, 0), mini(ceili(cx + rx) + 1, w)):
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := nx * nx + ny * ny
			if r2 > 1.0:
				continue
			var f := fposmod((atan2(ny, nx) + ph) / TAU * n_lobes, 1.0)
			var bite := 1.0 - sin(f * PI)
			if sqrt(r2) > 1.0 - bite * bite * depth:
				continue
			if only_over and im.get_pixel(x, y).a < 0.5:
				continue
			if flat.a > 0.0:
				im.set_pixel(x, y, flat)
				continue
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + 0.35).normalized()
			var t := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999) * steps + bias
			if speck > 0.0 and Px.rand01(x, y, sd) < speck:
				t += 1.0
			im.set_pixel(x, y, _pick(ramp, t, x, y))

## Crop a work canvas to its art, add room for the outline (+ `side` clear px left/right), outline
## it once with INK. Returns {"img", "origin"} where origin = `foot` mapped into the new image.
static func _finish(c: Image, foot: Vector2i, side: int = 0) -> Dictionary:
	var u := c.get_used_rect()
	var m := 1 + side
	var im := Px.img(u.size.x + m * 2, u.size.y + 2)
	im.blit_rect(c, u, Vector2i(m, 1))
	_outline(im)
	return {"img": im, "origin": foot - u.position + Vector2i(m, 1)}

## Same result as Px.outline(im, P.INK) (4-neighbour), on the raw bytes: ~4x faster.
static func _outline(im: Image) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var d := im.get_data()
	var o := d.duplicate()
	var ink := P.INK
	var st := w * 4
	for y in h:
		for x in w:
			var i := (y * w + x) * 4
			if d[i + 3] > 127:
				continue
			if (x > 0 and d[i - 1] > 127) or (x < w - 1 and d[i + 7] > 127) 					or (y > 0 and d[i - st + 3] > 127) or (y < h - 1 and d[i + st + 3] > 127):
				o[i] = ink.r8
				o[i + 1] = ink.g8
				o[i + 2] = ink.b8
				o[i + 3] = ink.a8
	im.set_data(w, h, false, Image.FORMAT_RGBA8, o)

## Soft ground shadow (Px.ground_shadow look) centred (dx, dy) from the object's foot point.
static func _shadow_sprite(rx: float, ry: float, dx: float, dy: float) -> Dictionary:
	var w := ceili(rx * 2.0) + 4
	var h := ceili(ry * 2.0) + 4
	var im := Px.img(w, h)
	Px.ground_shadow(im, w / 2.0, h / 2.0, rx, ry)
	return {"img": im, "origin": Vector2i(maxi(roundi(w / 2.0 - dx), 0), maxi(roundi(h / 2.0 - dy), 0))}

## Bark column from y0 (hidden in the canopy) down to the ground line gy, flaring into roots.
## Rows above `shade_to` sit in the canopy's shade (one tone darker).
static func _trunk(im: Image, cx: float, y0: int, gy: int, w_top: float, w_bot: float, lean: float,
		sd: int, shade_to: int) -> void:
	var hb := w_bot * 0.5
	for y in range(y0, gy + 1):
		var t := float(y - y0) / float(maxi(gy - y0, 1))
		var hw := lerpf(w_top, w_bot, t * t * t * t) * 0.5
		var xc := cx + lean * (1.0 - t) * (1.0 - t)
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var i := 3 if u < -0.5 else (2 if u < 0.2 else 1)
			var groove := absf(u - 0.05) < 0.16 or absf(u + 0.62) < 0.1
			if groove and Px.rand01(x, y / 3, sd) < 0.75:
				i -= 1
			if y < shade_to:
				i -= 1 if (y < shade_to - 1 or Px.bayer(x, y) < 0.5) else 0
			Px.put(im, x, y, P.BARK[clampi(i, 0, 3)])
	# roots: a prong each side and a small one in front, lit on their top-left
	var xb := cx
	for sgn in [-1.0, 1.0]:
		var bx: float = xb + sgn * (hb - 1.0)
		var pts := PackedVector2Array([Vector2(bx, gy - 4), Vector2(bx + sgn * 4.5, gy + 1.5), Vector2(bx - sgn * 2.5, gy + 1.5)])
		Px.poly(im, pts, P.BARK[2] if sgn < 0 else P.BARK[1])
		Px.put(im, int(bx + sgn * 3.0), gy + 1, P.BARK[1] if sgn < 0 else P.BARK[0])
	Px.rect(im, int(xb) - 1, gy, 3, 2, P.BARK[2])
	Px.put(im, int(xb) + 1, gy + 1, P.BARK[1])

## Broadleaf / tall canopy from a layout. Each clump: dark seam where it overlaps earlier clumps,
## the shaded clump, then 1-2 small lit leaf clusters on its top-left (upper clumps only).
static func _canopy(c: Image, layout: Array, cx: float, cy: float, hw: float, hh: float, ramp: Array,
		r: RandomNumberGenerator, sd: int, top_bias: float, bot_bias: float, mirror: bool,
		hi_ramp: Array = LEAF_HI) -> Array:
	var clumps: Array = []
	for e in layout:
		var u: float = (e[0] + r.randf_range(-0.06, 0.06)) * (-1.0 if mirror else 1.0)
		var vv: float = e[1] + r.randf_range(-0.05, 0.05)
		var rad: float = (e[2] + r.randf_range(-0.03, 0.04)) * hw
		clumps.append([cx + u * hw, cy + vv * hh, rad, vv])
	for i in clumps.size():
		var k: Array = clumps[i]
		var kx: float = k[0]
		var ky: float = k[1]
		var kr: float = k[2]
		var kv: float = k[3]
		var bias := lerpf(top_bias, bot_bias, clampf((kv + 0.75) / 1.4, 0.0, 1.0))
		var cr: Array = ramp if kv > -0.3 else [ramp[0], ramp[1], ramp[2], ramp[3], ramp[4], hi_ramp[3]]
		_clump(c, kx, ky, kr + 1.0, kr * 0.92 + 1.0, ramp, 0.0, sd + i, ramp[1], true)
		_clump(c, kx, ky, kr, kr * 0.92, cr, bias, sd + i)
		if kv > 0.3:
			continue
		for j in 1 + Px.hash3(sd, i, 5) % 2:
			var a := -2.5 + Px.rand01(sd, i, j) * 1.3
			var d := kr * (0.32 + 0.22 * Px.rand01(sd, j, i))
			var mx := kx + cos(a) * d
			var my := ky + sin(a) * d
			var mr := 2.6 + Px.rand01(i, j, sd) * 1.6
			_clump(c, mx + 1.0, my + 1.0, mr, mr * 0.85, ramp, 0.0, sd, ramp[2], true, 4.0)
			_clump(c, mx, my, mr, mr * 0.85, hi_ramp, bias * 0.8 - 0.2 - kv * 0.6, sd + j + 9, CLEAR, false, 4.0, 0.0)
	return clumps

# --- Trees --------------------------------------------------------------------------------------

static func _broadleaf(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 120)
	var hw := 22.0 + r.randf_range(-1.0, 1.5) - v * 1.0
	var hh := hw * r.randf_range(1.06, 1.12)
	var cx := 55.0
	var cy := 6.0 + hh
	var gy := int(cy + hh + 15.0 + r.randf_range(-1.0, 1.0))
	_trunk(c, cx, int(cy), gy, 7.0, 11.0, r.randf_range(-1.5, 1.5), sd, int(cy + hh * 0.86) + 3)
	_canopy(c, BROAD, cx, cy, hw, hh, P.LEAF, r, sd, 1.1, -1.1, v == 1)
	var t := _finish(c, Vector2i(int(cx), gy), SWAY_M)
	t["sh"] = [hw * 1.0, hw * 0.42, hw * 0.35]
	return t

static func _tall(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var hw := 15.5 + r.randf_range(-0.5, 1.5)
	var hh := 28.0 + r.randf_range(-2.0, 2.0)
	var cx := 55.0
	var cy := 7.0 + hh
	var gy := int(cy + hh + 12.0)
	_trunk(c, cx, int(cy), gy, 6.0, 10.0, r.randf_range(-1.0, 1.0), sd, int(cy + hh * 0.85) + 3)
	var clumps := _canopy(c, TALL, cx, cy, hw, hh, LEAF_SUN, r, sd, 0.3, -1.2, v == 1,
		[LEAF_SUN[2], LEAF_SUN[3], LEAF_SUN[4], P.GRASS[4]])
	if v == 1:
		# blossom variant: small pink flowers dotted over the lit clumps
		for k in 16:
			var cl: Array = clumps[Px.hash3(sd, k, 21) % clumps.size()]
			var a := -2.6 + Px.rand01(sd, k, 22) * 2.6
			var d: float = cl[2] * (0.2 + 0.6 * Px.rand01(sd, k, 23))
			var bx := int(cl[0] + cos(a) * d)
			var by := int(cl[1] + sin(a) * d)
			if c.get_pixel(bx, by).a < 0.5 or c.get_pixel(bx + 1, by + 1).a < 0.5:
				continue
			c.set_pixel(bx, by, P.FLOWER[3])
			c.set_pixel(bx + 1, by, P.FLOWER[1])
			c.set_pixel(bx, by + 1, P.FLOWER[1])
			c.set_pixel(bx + 1, by + 1, P.BERRY[3])
	var t := _finish(c, Vector2i(int(cx), gy), SWAY_M)
	t["sh"] = [hw * 1.1, hw * 0.5, hw * 0.4]
	return t

static func _pine(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var tiers := 4 + v
	var hw := 23.0 + r.randf_range(-1.0, 1.0) - v * 3.0
	var ch := 66.0 + r.randf_range(-2.0, 2.0) + v * 6.0
	var cx := 55.0
	var top := 4.0
	var gy := int(top + ch + 9.0)
	_trunk(c, cx, int(top + ch * 0.6), gy, 5.0, 10.0, 0.0, sd, int(top + ch) + 2)
	var tl := ch / tiers
	for k in range(tiers - 1, -1, -1):
		var yb := top + tl * (k + 1)
		var yt := top if k == 0 else yb - tl * 1.75
		var wb := hw * (0.4 + 0.6 * float(k + 1) / tiers)
		var bias := lerpf(2.1, -1.0, float(k) / float(maxi(tiers - 1, 1)))
		_tier(c, cx, yt, yb, wb, PINE_HI, bias, sd + k, true)
		_tier(c, cx, yt, yb, wb, PINE_HI, bias, sd + k, false)
	c.set_pixel(int(cx), int(top) - 1, P.LEAF[4])
	c.set_pixel(int(cx), int(top) - 2, P.PINE[4])
	var t := _finish(c, Vector2i(int(cx), gy), SWAY_M)
	t["sh"] = [hw * 0.95, hw * 0.4, hw * 0.3]
	return t

## One pine tier: a drooping skirt with branch tips along the sides and a hem of big drooping
## fingers (dark creases between them). Flat cel tones, no dither. `shadow` paints the silhouette
## shifted (+1, +2) in the darkest tone over the tiers below.
static func _tier(im: Image, cx: float, yt: float, yb: float, wb: float, ramp: Array, bias: float,
		sd: int, shadow: bool) -> void:
	var ox := 1 if shadow else 0
	var oy := 3 if shadow else 0
	var ph := Px.rand01(sd, 1, 1)
	var fw := 6.0                                   # finger width
	for y in range(floori(yt), ceili(yb) + 6):
		var vy := clampf((y + 0.5 - yt) / (yb - yt), 0.0, 1.0)
		var hw := wb * pow(vy, 0.7) + 1.8 * _tri((y + ph * 4.0) / 4.0) * minf(vy * 3.0, 1.0)
		for x in range(floori(cx - hw) - 1, ceili(cx + hw) + 1):
			var dx := x + 0.5 - cx
			if absf(dx) > hw:
				continue
			var u := dx / maxf(hw, 1.0)
			var fx := dx / fw + ph
			var tooth := _tri(fx)
			var depth := 3.5 + 2.5 * Px.rand01(floori(fx), sd, 3)
			var bot := yb - 3.5 * (1.0 - u * u) + depth * tooth
			if y + 0.5 > bot:
				continue
			var px := x + ox
			var py := y + oy
			if not Px.inside(im, px, py):
				continue
			if shadow:
				if im.get_pixel(px, py).a > 0.5:
					im.set_pixel(px, py, ramp[0])
				continue
			var vv := clampf((y + 0.5 - yt) / maxf(bot - yt, 1.0), 0.0, 1.0)
			var t := 2.4 + bias - u * 1.4 - (vv - 0.5) * 1.3
			var up := bot - (y + 0.5)
			if tooth < 0.22 and up < depth + 1.0:
				t -= 1.0                              # crease between two fingers
			elif tooth > 0.45 and up > 1.5 and up < 4.0 and u < 0.5:
				t += 0.7                              # lit ridge along each finger
			if up < 1.5:
				t -= 1.0                              # dark underside of the hem
			if absf(dx) > hw - 1.2 and u < 0.0:
				t += 0.8                              # lit left rim
			im.set_pixel(px, py, ramp[clampi(floori(t), 0, ramp.size() - 1)])

# --- Small plants -------------------------------------------------------------------------------

static func _stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(40, 40)
	var cx := 20.0
	var gy := 30
	var hw := 6.0 + v
	var top := gy - 8 + v
	for y in range(top, gy + 1):
		var t := float(y - top) / float(gy - top)
		var w := hw + t * t * t * 2.5
		for x in range(floori(cx - w), ceili(cx + w)):
			var u := (x + 0.5 - cx) / w
			var i := 3 if u < -0.5 else (2 if u < 0.25 else 1)
			if absf(u - 0.05) < 0.14 and Px.rand01(x, y / 2, sd) < 0.8:
				i -= 1
			c.set_pixel(x, y, P.BARK[clampi(i, 0, 3)])
	for sgn in [-1.0, 1.0]:
		var bx: float = cx + sgn * (hw + 1.0)
		Px.poly(c, PackedVector2Array([Vector2(bx - sgn * 2.0, gy - 3), Vector2(bx + sgn * 3.5, gy + 1.5), Vector2(bx - sgn * 2.0, gy + 1.5)]),
			P.BARK[2] if sgn < 0 else P.BARK[1])
	# cut face: bark lip, pale wood, a growth ring, the pith and a drying crack
	var ry := hw * 0.5
	Px.ellipse(c, cx, top + 0.5, hw, ry + 0.5, P.BARK[3])
	Px.ellipse(c, cx, top + 0.5, hw - 1.0, ry - 0.5, P.PLANK[3])
	Px.ellipse(c, cx + 0.5, top + 1.0, hw - 1.5, ry - 1.2, P.PLANK[2])
	Px.ellipse(c, cx + 0.5, top + 0.5, hw * 0.55, ry * 0.5, P.WOOD[4])
	Px.ellipse(c, cx + 0.5, top + 0.5, hw * 0.55 - 1.0, maxf(ry * 0.5 - 1.0, 0.6), P.PLANK[3])
	c.set_pixel(int(cx), int(top), P.WOOD[2])
	Px.line(c, int(cx) + 1, int(top), int(cx + hw) - 2, int(top) + 1, P.PLANK[1])
	if v == 1:
		# a fresh sprout from the bark
		var sx := int(cx - hw) + 1
		var sy := int(top) + 4
		_stamp(c, sx - 4, sy - 4, [".HL..", "HLLM.", "..MS.", "...S."], {"H": P.LEAF[4], "L": P.LEAF[3], "M": P.LEAF[2], "S": P.LEAF[2]})
	return _finish(c, Vector2i(int(cx), gy), 0)

## The berry bush; `berries` false = the same silhouette after picking.
static func _bush(sd: int, berries: bool) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 30
	var parts := [[-6.0, -10.0, 6.5, 0.35], [6.0, -11.0, 6.5, 0.3], [0.0, -14.0, 6.5, 0.55],
		[-8.0, -5.0, 5.5, -0.25], [8.5, -5.0, 5.5, -0.45], [0.5, -6.0, 7.5, -0.15]]
	for i in parts.size():
		var p: Array = parts[i]
		var px: float = cx + p[0]
		var py: float = gy + p[1]
		var pr: float = p[2]
		_clump(c, px, py, pr + 1.0, pr * 0.85 + 1.0, P.LEAF, 0.0, sd + i, P.LEAF[1], true, 4.0)
		_clump(c, px, py, pr, pr * 0.85, P.LEAF, p[3], sd + i, CLEAR, false, 4.0)
		var a := -2.3
		_clump(c, px + cos(a) * pr * 0.4 + 1.0, py + sin(a) * pr * 0.4 + 1.0, 2.6, 2.2, P.LEAF, 0.0, sd, P.LEAF[2], true, 4.0)
		_clump(c, px + cos(a) * pr * 0.4, py + sin(a) * pr * 0.4, 2.6, 2.2, P.LEAF, p[3] + 1.2, sd + i, CLEAR, false, 4.0, 0.0)
	var spots := [[-8, -12], [3, -16], [6, -9], [-3, -6], [9, -4], [-10, -4], [2, -11]]
	for i in spots.size():
		var bx: int = int(cx) + spots[i][0]
		var by: int = gy + spots[i][1]
		if berries:
			_berry(c, bx, by)
			_berry(c, bx + 2, by + 1)
			if i % 2 == 0:
				_berry(c, bx, by + 2)
		else:
			c.set_pixel(bx + 1, by + 1, P.LEAF[0])
			c.set_pixel(bx + 2, by + 2, P.LEAF[1])
	return _finish(c, Vector2i(int(cx), gy), 0)

## One 2x2 berry: warm highlight top-left, deep tone bottom-right, a dark pixel of shade below.
static func _berry(im: Image, x: int, y: int) -> void:
	Px.put(im, x, y, P.BERRY[3])
	Px.put(im, x + 1, y, P.BERRY[2])
	Px.put(im, x, y + 1, P.BERRY[2])
	Px.put(im, x + 1, y + 1, P.BERRY[1])
	if im.get_pixel(clampi(x + 1, 0, im.get_width() - 1), clampi(y + 2, 0, im.get_height() - 1)).a > 0.5:
		Px.put(im, x + 1, y + 2, P.LEAF[0])

## Faceted boulder: a lumpy rounded body split into Voronoi facets, each facet one cel tone from
## its own normal (top facets catch the light), a lit top-left rim, a crack, optional moss.
static func _boulder(v: int, sd: int, rx: float, ry: float) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 32
	if v == 2:
		_rock(c, cx + rx * 0.62, gy, rx * 0.5, ry * 0.55, sd + 50)
		_rock(c, cx - 2.0, gy - 1, rx * 0.85, ry, sd)
	else:
		_rock(c, cx, gy, rx, ry, sd)
	if v == 0:
		var mx := cx - rx * 0.25
		var my := gy - ry * 1.62
		_clump(c, mx + 1.0, my + 1.0, 4.5, 2.4, P.LAWN, 0.0, sd, P.LAWN[1], true, 3.0)   # moss in the lawn's greens (look-lk3)
		_clump(c, mx, my, 4.5, 2.4, P.LAWN, 0.6, sd, CLEAR, false, 3.0, 0.0)
	return _finish(c, Vector2i(int(cx), gy), 0)

static func _rock(im: Image, cx: float, gy: float, rx: float, ry: float, sd: int) -> void:
	var layer := Px.img(im.get_width(), im.get_height())
	var cy := gy - ry * 0.8
	var l := Px.LIGHT.normalized()
	var base := [[0.0, -0.62], [-0.55, -0.28], [0.5, -0.34], [-0.78, 0.32], [0.02, 0.22], [0.72, 0.3], [-0.3, 0.78], [0.38, 0.8]]
	var seeds: Array[Vector2] = []
	var tones: Array[float] = []
	for i in base.size():
		var sp := Vector2(base[i][0] + (Px.rand01(sd, i, 1) - 0.5) * 0.3, base[i][1] + (Px.rand01(sd, i, 2) - 0.5) * 0.3)
		seeds.append(sp)
		var n := Vector3(sp.x, sp.y * 1.1, sqrt(maxf(0.08, 1.0 - sp.length_squared())) + 0.2).normalized()
		tones.append(clampf((n.dot(l) + 0.2) / 1.1, 0.0, 0.999) * 4.0 + 0.5)
	for y in range(maxi(floori(cy - ry) - 2, 0), mini(int(gy) + 1, layer.get_height())):
		for x in range(maxi(floori(cx - rx) - 2, 0), mini(ceili(cx + rx) + 2, layer.get_width())):
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var a := atan2(ny, nx)
			var rr := 1.0 - 0.16 * Px.noise(cos(a) * 2.2 + 9.0, sin(a) * 2.2 + 9.0, sd, 1.0)
			if nx * nx + ny * ny > rr * rr or y + 0.5 > gy:
				continue
			var p := Vector2(nx, ny)
			var best := 0
			var bd := 1e9
			for i in seeds.size():
				var d := p.distance_squared_to(seeds[i])
				if d < bd:
					bd = d
					best = i
			var t: float = tones[best]
			if gy - (y + 0.5) < 2.0:
				t -= 1.0
			layer.set_pixel(x, y, P.STONE[clampi(floori(t), 0, 4)])
	Px.edge_light(layer, P.STONE[4], CLEAR)
	# a crack running down from the top facet
	var kx := int(cx + rx * 0.15)
	var ky := int(cy - ry * 0.35)
	Px.tint(layer, kx, ky, P.STONE[1]); Px.tint(layer, kx + 1, ky + 1, P.STONE[1])
	Px.tint(layer, kx + 1, ky + 2, P.STONE[0]); Px.tint(layer, kx + 2, ky + 3, P.STONE[1])
	Px.paste(im, layer, 0, 0)

# --- Crops (fill one 32x32 farmland tile; rows repeat every 32 px so fields join seamlessly) -----

## Tiny pixel maps: one string per row, '.' = empty, other chars looked up in `pal`.
static func _stamp(im: Image, x: int, y: int, rows: Array, pal: Dictionary) -> void:
	for j in rows.size():
		var row: String = rows[j]
		for i in row.length():
			var ch := row[i]
			if ch != ".":
				Px.put(im, x + i, y + j, pal[ch])

const SPROUT_S := ["HL...", ".LS..", "..SMM", "..S.."]
const SPROUT_L := ["..H..", "HLS..", "..S.M", "..SMM", "..S.."]

static func _crop_young(sd: int) -> Image:
	var im := Px.img(32, 34)
	var pal := {"H": P.LEAF[4], "L": P.LEAF[3], "M": P.LEAF[2], "S": P.LEAF[2]}
	for row in 4:
		var by := 9 + row * 8           # ground line of the row
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var bx := off + k * 8 - 4
			var big := Px.hash3(sd, row, k % 4) % 3 != 0
			var rows: Array = SPROUT_L if big else SPROUT_S
			var sw: int = (rows[0] as String).length()
			_stamp(im, bx - sw / 2, by - rows.size(), rows, pal)
	_outline(im)
	return im

static func _crop_ripe(sd: int) -> Image:
	var im := Px.img(32, 38)
	for row in 4:
		var by := 13 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			_sheaf(im, off + k * 8 - 4, by, Px.hash3(sd, row, k % 4))
	_outline(im)
	return im

## One wheat bunch, 8 px pitch: three 2 px ears (the middle one tallest, lit left column) over a
## bundled stalk with a dark foot.
static func _sheaf(im: Image, x: int, by: int, hs: int) -> void:
	var tops := [by - 10 - (hs & 1), by - 12, by - 10 - ((hs >> 1) & 1)]
	for e in 3:
		var ex: int = x + e * 3
		var et: int = tops[e]
		for r in 5:
			Px.put(im, ex, et + r, P.WHEAT[3] if r < 4 else P.WHEAT[2])
			Px.put(im, ex + 1, et + r, P.WHEAT[2] if r < 3 else P.WHEAT[1])
		Px.put(im, ex, et - 1, P.WHEAT[3])
	for y in range(by - 6, by + 1):
		for c in range(1, 7):
			var col: Color = P.WHEAT[2] if (c == 1 or c == 3) else P.WHEAT[1]
			if y == by or c == 6:
				col = P.WHEAT[0]
			Px.put(im, x + c, y, col)

# --- Grass tufts and flowers --------------------------------------------------------------------

# Grass tufts: spiky blades rising from a low mound (h sunlit tip, l lit, m mid, d shade), in the LAWN greens so they
# sit in the lawn ground's hue (look-lk3; the old GRASS ramp read lime on it).
const TUFTS := [
	["...h.....", ".h.l..h..", ".l.lm.lm.", "llmlmmlmm", "dmmmmmmmd"],
	["..h....", "h.l..h.", "lmlm.lm", "lmmmmmd"],
	["......h....", "..h...l..h.", "h.l.h.lm.l.", "l.lmlmlm.lm", "lmlmmmmmmmd"],
	["....h...", "..h.l...", "..l.lm.h", "h.lmlm.l", "lmlmmmlm", "dmmmmmmd"],
]

static func _tuft(v: int, _sd: int) -> Dictionary:
	var c := Px.img(20, 14)
	var rows: Array = TUFTS[v]
	var w: int = (rows[0] as String).length()
	var gy := 10
	_stamp(c, 10 - w / 2, gy - rows.size() + 1, rows, {"h": P.LAWN[4], "l": P.LAWN[3], "m": P.LAWN[2], "d": P.LAWN[1]})
	return _finish(c, Vector2i(10, gy), SWAY_M)

const BLOOM := [".pp.", "pcpd", "ppdd", ".dd."]

## Flower clump: a leafy base with 2-3 round blooms (petals lit top-left, a centre dot).
static func _flower(v: int, sd: int) -> Dictionary:
	var c := Px.img(24, 20)
	var cx := 12
	var gy := 14
	var cols := [[P.FLOWER[0], P.WHEAT[2], P.WOOD[2]], [P.FLOWER[1], P.BERRY[3], P.FLOWER[0]], [P.FLOWER[2], P.WATER[3], P.FLOWER[0]]]
	var pal := {"p": cols[v][0], "d": cols[v][1], "c": cols[v][2]}
	_stamp(c, cx - 4, gy - 2, [".L..LM..", "LLMLMMM.", ".MMMDMD."], {"L": P.LAWN[3], "M": P.LAWN[2], "D": P.LAWN[1]})
	var heads := [[-4, -6], [1, -8], [-1, -4]]
	var cnt := 2 + Px.hash3(sd, v, 1) % 2
	for i in cnt:
		_stamp(c, cx + heads[i][0], gy + heads[i][1], BLOOM, pal)
	return _finish(c, Vector2i(cx, gy), SWAY_M)
