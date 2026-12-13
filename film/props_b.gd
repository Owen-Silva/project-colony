extends RefCounted
## Film-only props for Shot B (night at the edge of the village), drawn in code with the game's own pixel
## helpers (game/art/px.gd, the character recipes) and palette, so they sit in the real world without a seam.
## Nothing here is game art copied and changed: the wreck, the seated old hero and the child are new drawings
## that call the game's part builders (arms, torso, cape, heads) the way the game's own recipes do.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")
const F = preload("res://game/art/family_art.gd")

# --- The wreck: an old ship's hull, nose sunk into the ground, a breach on top with trees growing out ---------

const W := 216
const H := 112
const GROUND := 96        # image row of the ground line at the stern: the sprite's foot
const XS := 30            # stern end of the hull body
const XN := 206           # nose: dives into the earth
const BX := 80.0          # breach centre (x) on the hull top
const BRX := 19.0         # breach half-width
const BRY := 6.0          # breach half-height
const SEED := 4071

static func _u(x: float) -> float:
	return clampf((x - XS) / float(XN - XS), 0.0, 1.0)

static func ground_y(x: float) -> float:
	return GROUND + 3.0 * _u(x)

## Top silhouette of the hull at image column x (curves down into the earth over the last fifth: the nose).
static func top_y(x: float) -> float:
	var u := _u(x)
	var t := 40.0 + 12.0 * u
	if u > 0.78:
		var k := (u - 0.78) / 0.22
		t += (ground_y(x) - t) * k * k
	return t

static func breach_y() -> float:
	return top_y(BX) + 7.0

## The hull as one image plus the lip (the hull in front of the breach, drawn again over the tree trunks).
static func wreck() -> Dictionary:
	var im := Px.img(W, H)
	var idx := PackedInt32Array()
	idx.resize(W * H)
	idx.fill(-1)
	_engines(im)
	_end_cap(im)
	# hull body: a lying cylinder, lit by the moon from the top left; plates hammered by noise; ordered dither
	for x in range(XS, XN + 1):
		var t := top_y(x)
		var g := ground_y(x)
		var hgt := g - t
		if hgt < 1.0:
			continue
		for y in range(floori(t), ceili(g)):
			var v := clampf((y + 0.5 - t) / hgt, 0.0, 1.0)
			var th := v * 1.75
			var b := 0.8 * cos(th) + 0.45 * sin(th) - 0.10 * _u(x)
			b += (Px.noise(x, y, SEED, 5.0) - 0.5) * 0.10
			b += (Px.bayer(x, y) - 0.5) * 0.07
			var i := 0 if b < 0.48 else (1 if b < 0.70 else (2 if b < 0.90 else 3))
			idx[y * W + x] = i
			im.set_pixel(x, y, P.METAL[i])
	# plate seams: two long rows and a vertical seam every 24 px, rivets lit on the seams
	for x in range(XS + 2, XN - 6):
		var t := top_y(x)
		var hgt := ground_y(x) - t
		if hgt < 8.0:
			continue
		for fr in [0.34, 0.67]:
			var ys := roundi(t + hgt * fr)
			_shade(im, idx, x, ys, -1)
			if x % 6 == 0:
				_shade(im, idx, x, ys - 1, 1)
	var sx := XS + 14
	while sx < XN - 16:
		var t := top_y(sx)
		for y in range(ceili(t) + 1, ceili(ground_y(sx))):
			_shade(im, idx, sx, y, -1)
			if (y - ceili(t)) % 5 == 2:
				_shade(im, idx, sx + 2, y, 1)
		sx += 24
	# dead portholes along the middle row
	for px in [44, 64, 120, 146, 168]:
		var t := top_y(px)
		var py := roundi(t + (ground_y(px) - t) * 0.5)
		Px.ellipse(im, px + 0.5, py + 0.5, 2.7, 2.7, P.INK)
		Px.ellipse(im, px + 0.5, py + 0.5, 1.6, 1.6, P.METAL[0])
		Px.put(im, px - 1, py - 1, P.METAL[2])
	# a faded red hull band (the ark's red ring from the fleet shot), worn through to the metal in places
	for x in range(176, 183):
		for y in range(ceili(top_y(x)) + 1, ceili(ground_y(x)) - 1):
			if idx[y * W + x] < 0 or Px.noise(x, y, SEED + 7, 3.0) > 0.64:
				continue
			var i := idx[y * W + x]
			im.set_pixel(x, y, P.CLOTH_RED[2] if i >= 3 else (P.CLOTH_RED[1] if i >= 1 else P.CLOTH_RED[0]))
	# rust: small patches, more of them low down where the wet sits, then grime splashed up from the ground
	for x in range(XS, XN + 1):
		var t := top_y(x)
		var hgt := ground_y(x) - t
		if hgt < 1.0:
			continue
		for y in range(floori(t), ceili(ground_y(x))):
			var i := idx[y * W + x]
			if i < 0:
				continue
			var v := (y + 0.5 - t) / hgt
			# rust sits one value step off the metal it eats (low contrast), with a darker core only where it is thick
			var rn := Px.noise(x, y, SEED + 3, 3.0)
			var rt := 0.88 - 0.10 * v
			if rn > rt:
				var deep := rn > rt + 0.06
				im.set_pixel(x, y, (P.LEATHER[1] if deep else P.LEATHER[2]) if i >= 2 else (P.LEATHER[0] if deep else P.LEATHER[1]))
			elif v > 0.82 and Px.bayer(x, y) < (v - 0.82) * 5.0:
				im.set_pixel(x, y, P.METAL[0] if Px.noise(x, y, SEED + 5, 3.0) > 0.5 else P.LEATHER[0])
	for x in range(XS + 3, XN - 10, 3):
		if Px.rand01(x, 1, SEED) > 0.28:
			continue
		var t := top_y(x)
		var hgt := ground_y(x) - t
		var y0 := roundi(t + hgt * (0.34 if Px.rand01(x, 2, SEED) < 0.5 else 0.67)) + 1
		var n := 3 + int(Px.rand01(x, 3, SEED) * 10.0)
		for k in n:
			var y := y0 + k
			if y < H and idx[y * W + x] >= 0 and (k < n - 2 or Px.bayer(x, y) < 0.5):
				im.set_pixel(x, y, P.LEATHER[2] if idx[y * W + x] >= 2 else P.LEATHER[1])
	_breach(im, idx)
	# moss along the top, a few grass blades above it, vines hanging down the side
	for x in range(XS - 2, XN - 4):
		var t := top_y(x)
		var m := Px.noise(x, 0, SEED + 11, 7.0)
		var thick := clampi(int((m - 0.30) * 9.0), 0, 4)
		for d in thick:
			var y := floori(t) + d
			if Px.inside(im, x, y) and im.get_pixel(x, y).a > 0.5 and idx[y * W + x] >= 0:
				im.set_pixel(x, y, P.GRASS[3] if d == 0 else (P.GRASS[2] if d == 1 else P.GRASS[1]))
		if thick > 1 and Px.rand01(x, 5, SEED) > 0.55:
			Px.put(im, x, floori(t) - 1, P.GRASS[2])
			if Px.rand01(x, 6, SEED) > 0.6:
				Px.put(im, x, floori(t) - 2, P.GRASS[3])
		if thick > 0 and Px.rand01(x, 7, SEED) > 0.86:
			var n := 6 + int(Px.rand01(x, 8, SEED) * 16.0)
			for k in n:
				var y := floori(t) + thick + k
				var vx := x + roundi(sin((k + x) * 0.7) * 0.8)
				if y < ceili(ground_y(x)) - 2 and idx[y * W + vx] >= 0:
					im.set_pixel(vx, y, P.LEAF[2] if k % 3 == 0 else P.LEAF[1])
	_nose_mound(im)
	_berm(im)
	Px.outline(im, P.INK)
	# drop shadow on the grass in front (only on empty pixels, so it sits under the hull)
	for y in range(GROUND, H):
		for x in W:
			var dx := (x + 0.5 - (XS + XN) * 0.5) / 108.0
			var dy := (y + 0.5 - (GROUND + 3.0)) / 8.0
			if dx * dx + dy * dy <= 1.0 and im.get_pixel(x, y).a < 0.01:
				im.set_pixel(x, y, P.SHADOW)
	# the lip: everything below the breach's near edge, across the breach, drawn again over the trunks
	var lip := Px.img(W, H)
	var by := breach_y()
	for x in range(floori(BX - BRX - 3.0), ceili(BX + BRX + 4.0)):
		var dx := (x + 0.5 - BX) / (BRX + 1.5)
		var near := by + BRY * sqrt(maxf(1.0 - dx * dx, 0.0)) - 1.0
		for y in range(maxi(floori(near), 0), H):
			var c := im.get_pixel(x, y)
			if c.a > 0.0 and not (y < near + 2.0 and (c == P.INK or c == P.INK_SOFT)):
				lip.set_pixel(x, y, c)
	return {"img": im, "lip": lip}

static func _shade(im: Image, idx: PackedInt32Array, x: int, y: int, d: int) -> void:
	if not Px.inside(im, x, y):
		return
	var i := idx[y * W + x]
	if i < 0:
		return
	var j := clampi(i + d, 0, 4)
	im.set_pixel(x, y, P.METAL[j])

static func _engines(im: Image) -> void:
	# small upper bell, then the big main bell, half sunk; mouths dark and scorched
	var cy := 50.0
	Px.poly(im, PackedVector2Array([Vector2(XS - 2, cy - 6), Vector2(XS - 2, cy + 6), Vector2(XS - 14, cy + 9),
		Vector2(XS - 14, cy - 9)]), P.METAL[1])
	Px.rect(im, XS - 14, int(cy) - 9, 12, 2, P.METAL[2])
	Px.ellipse(im, XS - 14.0, cy, 2.5, 9.0, P.INK)
	cy = 76.0
	Px.poly(im, PackedVector2Array([Vector2(XS - 2, cy - 15), Vector2(XS - 2, cy + 15), Vector2(XS - 25, cy + 23),
		Vector2(XS - 25, cy - 23)]), P.METAL[1])
	for x in range(XS - 25, XS - 1):
		var k := float(XS - 2 - x) / 23.0
		var top := cy - 15.0 - 8.0 * k
		for y in range(ceili(top), ceili(top) + 3):
			Px.put(im, x, y, P.METAL[3] if y == ceili(top) else P.METAL[2])
		var bot := cy + 15.0 + 8.0 * k
		for y in range(floori(bot) - 6, ceili(bot)):
			if Px.bayer(x, y) < 0.6:
				Px.put(im, x, y, P.METAL[0])
		if k > 0.6:
			for y in range(ceili(top) + 3, floori(bot) - 6):
				if Px.bayer(x, y) < (k - 0.6) * 1.6:
					Px.put(im, x, y, P.LEATHER[0])     # heat scorch near the mouth
	Px.ellipse(im, XS - 25.0, cy, 3.5, 23.0, P.METAL[0])
	Px.ellipse(im, XS - 24.5, cy, 2.2, 21.0, P.INK)

static func _end_cap(im: Image) -> void:
	var t := top_y(XS)
	var g := ground_y(XS)
	Px.shaded_ellipse(im, XS + 0.5, (t + g) * 0.5, 7.0, (g - t) * 0.5 + 1.0, P.METAL, 0, 3, true, 0.5)
	# a hatch on the end cap
	Px.rect(im, XS - 4, int(t) + 14, 3, 9, P.INK_SOFT)
	Px.rect(im, XS - 4, int(t) + 14, 1, 9, P.METAL[0])

static func _breach(im: Image, idx: PackedInt32Array) -> void:
	var by := breach_y()
	for y in range(floori(by - BRY - 3.0), ceili(by + BRY + 3.0)):
		for x in range(floori(BX - BRX - 4.0), ceili(BX + BRX + 4.0)):
			if not Px.inside(im, x, y) or idx[y * W + x] < 0:
				continue
			var dx := (x + 0.5 - BX) / BRX
			var dy := (y + 0.5 - by) / BRY
			var r := sqrt(dx * dx + dy * dy) + (Px.noise(x, y, SEED + 21, 3.0) - 0.5) * 0.36
			if r < 1.0:
				var c: Color = P.INK
				if dy < -0.30:
					c = P.INK_SOFT                      # the inside of the far wall
				if dy < -0.72 and r > 0.78:
					c = P.METAL[0]                      # cut edge of the far rim
				im.set_pixel(x, y, c)
				idx[y * W + x] = -2
			elif r < 1.2 and dy > -0.1:
				im.set_pixel(x, y, P.METAL[4] if dy > 0.6 and Px.bayer(x, y) < 0.5 else P.METAL[3])   # torn near edge
	# peeled plates bent up and out round the hole
	var petals := [
		[Vector2(BX - 16, by - 3), Vector2(BX - 9, by - 5), Vector2(BX - 18, by - 13)],
		[Vector2(BX + 5, by - 5), Vector2(BX + 12, by - 4), Vector2(BX + 15, by - 12)],
		[Vector2(BX - 20, by + 1), Vector2(BX - 17, by - 3), Vector2(BX - 27, by - 4)],
		[Vector2(BX + 17, by - 2), Vector2(BX + 19, by + 2), Vector2(BX + 27, by - 3)],
		[Vector2(BX - 4, by + 5), Vector2(BX + 3, by + 5), Vector2(BX - 2, by + 10)],
	]
	for pt in petals:
		var a: Vector2 = pt[0]
		var b: Vector2 = pt[1]
		var tip: Vector2 = pt[2]
		Px.poly(im, PackedVector2Array([a, b, tip]), P.METAL[2])
		C._seg(im, a, tip, P.METAL[4] if tip.y < by else P.METAL[3])
		C._seg(im, b, tip, P.METAL[1])

static func _nose_mound(im: Image) -> void:
	var cx := XN - 16.0
	var g := ground_y(XN)
	Px.ellipse(im, cx, g, 30.0, 9.0, P.DIRT[1])
	Px.ellipse(im, cx - 3.0, g - 2.0, 24.0, 6.0, P.DIRT[2])
	for x in range(int(cx - 28.0), int(cx + 29.0)):
		for y in range(int(g - 9.0), int(g + 9.0)):
			if Px.inside(im, x, y) and (im.get_pixel(x, y) == P.DIRT[2] or im.get_pixel(x, y) == P.DIRT[1]):
				var n := Px.noise(x, y, SEED + 31, 4.0)
				if n > 0.58:
					im.set_pixel(x, y, P.GRASS[1] if n < 0.7 else P.GRASS[2])
				elif n < 0.22:
					im.set_pixel(x, y, P.DIRT[0])
	# clods thrown along the ploughed furrow
	for k in 9:
		var x := int(cx - 34.0 - k * 7.0 + Px.rand01(k, 1, SEED) * 4.0)
		var y := int(ground_y(x) + 2.0 + Px.rand01(k, 2, SEED) * 3.0)
		Px.rect(im, x, y, 2, 1, P.DIRT[1])
		Px.put(im, x, y - 1, P.DIRT[2])

static func _berm(im: Image) -> void:
	# earth heaped round the base where the hull settled in, grass grown back over it
	for x in range(XS - 26, XN - 10):
		var g := ground_y(maxf(x, XS))
		var hh := 2.0 + 2.0 * Px.noise(x, 0, SEED + 41, 6.0)
		for y in range(floori(g - hh), ceili(g + 2.0)):
			if not Px.inside(im, x, y):
				continue
			var n := Px.noise(x, y, SEED + 43, 3.0)
			var c: Color = P.GRASS[1] if n > 0.45 else (P.DIRT[1] if n > 0.25 else P.DIRT[0])
			if y == floori(g - hh) and n > 0.45:
				c = P.GRASS[2]
			im.set_pixel(x, y, c)
		if Px.rand01(x, 9, SEED) > 0.7:
			Px.put(im, x, floori(g - hh) - 1, P.GRASS[2])

# --- The old hero, seated, white-haired: the game's hero parts (cape, red tabard, shoulder plate) -------------

const OLD_SEAT := Vector2(25, 39)     # cell point that sits on the hull

## q: by (breath 0/1), blink, pose ("idle" | "mid" | "point"), look (head 1 px up)
static func old_man(q: Dictionary) -> Image:
	var cell := 48
	var im := Px.img(cell, cell)
	var by: int = q.get("by", 0)
	var pose: String = q.get("pose", "idle")
	var hb: int = by + 1 - (1 if q.get("look", false) else 0)
	var cx := 25.0
	var cy := 33.0 + by
	var c := Vector2(cx, cy)
	var cloth: Array = P.CLOTH_RED
	var sf := Vector2(cx + 3.0, cy - 3.0)
	var sb := Vector2(cx - 3.5, cy - 3.0)
	var L := Px.img(cell, cell)
	C._cape(L, cx, cy, 0)
	C._layer_on(im, L)
	# far arm: hand propped on the hull behind him
	L = Px.img(cell, cell)
	C._arm(L, sb, c + Vector2(-7, 5), cloth[1], P.SKIN[1], P.SKIN[2])
	Px.shaded_ellipse(L, sb.x - 1.5, sb.y - 0.5, 3.2, 2.6, P.METAL, 1, 3, false, 0.4)
	C._layer_on(im, L)
	# seated legs: thighs forward, shins hanging over the hull's side
	L = Px.img(cell, cell)
	_sit_leg(L, int(cx) - 3, 36, int(cx) + 10, 44, P.LEATHER[0], P.LEATHER[1])
	C._layer_on(im, L)
	L = Px.img(cell, cell)
	_sit_leg(L, int(cx) - 2, 37, int(cx) + 12, 45, P.LEATHER[1], P.LEATHER[2])
	C._layer_on(im, L)
	L = Px.img(cell, cell)
	C._torso(L, cx, cy, 0, cloth, true)
	C._layer_on(im, L)
	var head: Image = F._head_elder(q.get("blink", false))
	L = Px.img(cell, cell)
	L.blit_rect(head, Rect2i(Vector2i.ZERO, head.get_size()), Vector2i(int(cx) - 9, 11 + hb))
	C._layer_on(im, L)
	# near arm: on the knee, then raised to point up past the brightest star
	L = Px.img(cell, cell)
	match pose:
		"mid":
			C._arm(L, sf, c + Vector2(11, -5), cloth[2], P.SKIN[2], P.SKIN[3], c + Vector2(9, -1))
		"point":
			var h := c + Vector2(13, -12)
			C._arm(L, sf, h, cloth[2], P.SKIN[2], P.SKIN[3], c + Vector2(9, -4))
			Px.put(L, roundi(h.x) + 2, roundi(h.y) - 2, P.SKIN[3])      # the finger
			Px.put(L, roundi(h.x) + 3, roundi(h.y) - 3, P.SKIN[2])
		_:
			C._arm(L, sf, c + Vector2(10, 3), cloth[2], P.SKIN[2], P.SKIN[3])
	C._layer_on(im, L)
	C._ink(im)
	return im

static func _sit_leg(im: Image, hip_x: int, y: int, knee_x: int, foot_y: int, base: Color, hi: Color) -> void:
	Px.rect(im, hip_x, y, knee_x - hip_x + 2, 3, base)            # thigh
	Px.rect(im, hip_x, y, knee_x - hip_x + 1, 1, hi)
	Px.rect(im, knee_x - 1, y + 2, 3, foot_y - y - 1, base)       # shin
	Px.rect(im, knee_x - 1, y + 2, 1, foot_y - y - 2, hi)
	Px.rect(im, knee_x - 1, foot_y - 1, 5, 2, base)               # boot, toe forward
	Px.rect(im, knee_x - 1, foot_y - 1, 2, 1, hi)

# --- The child: the game's kid parts (smock, teal sash, kid head), seated, legs swinging ---------------------

const KID_SEAT := Vector2(15, 26)     # cell point that sits on the hull (after the flip: faces left)

## q: by (breath), blink, sw (shin swing -1..1), look (head 1 px up)
static func child(q: Dictionary) -> Image:
	var cell := 32
	var im := Px.img(cell, cell)
	var by: int = q.get("by", 0)
	var hb: int = by - (1 if q.get("look", false) else 0)
	var sw: int = q.get("sw", 0)
	var cx := 16.0
	var cy := 22.5 + by
	var c := Vector2(cx, cy)
	var L := Px.img(cell, cell)
	F._kid_arm(L, Vector2(cx - 2.5, cy - 2.0), c + Vector2(3, 3), F.SMOCK[1], P.SKIN[1])
	C._layer_on(im, L)
	L = Px.img(cell, cell)
	_kid_sit_leg(L, int(cx) - 2, 24, int(cx) + 5, 29, -sw, P.LEATHER[0], P.LEATHER[1])
	C._layer_on(im, L)
	L = Px.img(cell, cell)
	_kid_sit_leg(L, int(cx) - 1, 25, int(cx) + 7, 30, sw, P.LEATHER[1], P.LEATHER[2])
	C._layer_on(im, L)
	L = Px.img(cell, cell)
	F._kid_torso(L, cx, cy, 0)
	C._layer_on(im, L)
	var head: Image = F._head_kid(q.get("blink", false))
	L = Px.img(cell, cell)
	L.blit_rect(head, Rect2i(Vector2i.ZERO, head.get_size()), Vector2i(int(cx) - 7, 7 + hb))
	C._layer_on(im, L)
	L = Px.img(cell, cell)
	F._kid_arm(L, Vector2(cx + 2.0, cy - 2.0), c + Vector2(5, 3), F.SMOCK[2], P.SKIN[2])
	C._layer_on(im, L)
	C._ink(im)
	return Px.flipped(im)

static func _kid_sit_leg(im: Image, hip_x: int, y: int, knee_x: int, foot_y: int, swing: int, base: Color, hi: Color) -> void:
	Px.rect(im, hip_x, y, knee_x - hip_x + 1, 2, base)
	Px.rect(im, hip_x, y, knee_x - hip_x, 1, hi)
	C._seg(im, Vector2(knee_x, y + 1), Vector2(knee_x + swing, foot_y - 1), base, 2)
	Px.rect(im, knee_x + swing, foot_y - 1, 3, 1, base)           # shoe, toe forward

# --- The lantern on the hull between them ---------------------------------------------------------------

const LANTERN_FOOT := Vector2(4, 12)

static func lantern() -> Image:
	var im := Px.img(9, 14)
	Px.rect(im, 3, 1, 3, 1, P.METAL[2])                 # handle
	Px.put(im, 2, 2, P.METAL[1])
	Px.put(im, 6, 2, P.METAL[1])
	Px.rect(im, 2, 3, 5, 2, P.BRASS[1])                 # cap
	Px.rect(im, 3, 3, 3, 1, P.BRASS[3])
	Px.rect(im, 2, 5, 5, 5, P.FIRE[3])                  # glass, flame
	Px.rect(im, 3, 6, 3, 3, P.FIRE[4])
	Px.rect(im, 4, 6, 1, 2, P.WHITE)
	Px.rect(im, 2, 5, 1, 5, P.BRASS[1])                 # bars
	Px.rect(im, 6, 5, 1, 5, P.BRASS[0])
	Px.rect(im, 1, 10, 7, 2, P.BRASS[1])                # base
	Px.rect(im, 2, 10, 5, 1, P.BRASS[2])
	Px.outline(im, P.INK)
	return im

## A soft pixel glow (three dithered rings of the game's GLOW colour), drawn additively above the night.
static func glow(r: int) -> Image:
	var s := r * 2 + 1
	var im := Px.img(s, s)
	for y in s:
		for x in s:
			var d := Vector2(x - r, y - r).length() / float(r)
			if d > 1.0:
				continue
			var a := 0.0
			if d < 0.18:
				a = 0.55
			elif d < 0.42:
				a = 0.30 if d < 0.36 or Px.bayer(x, y) < 0.5 else 0.14
			elif d < 0.75:
				a = 0.14 if d < 0.68 or Px.bayer(x, y) < 0.5 else 0.06
			else:
				a = 0.06 if Px.bayer(x, y) < 0.5 * (1.0 - d) / 0.25 + 0.2 else 0.0
			if a > 0.0:
				im.set_pixel(x, y, Color(P.GLOW.r, P.GLOW.g, P.GLOW.b, a))
	return im
