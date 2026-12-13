extends RefCounted
## Film-only props for Shot B (night at the edge of the village), drawn in code with the game's own pixel
## helpers (game/art/px.gd, the character recipes) and palette, so they sit in the real world without a seam.
## Nothing here is game art copied and changed: the wreck, the seated old hero, the child, the lamp posts and
## the villager's lantern are new drawings that call the game's part builders the way the game's recipes do.
##
## The wreck is the family ship from Shot A, long after: the orange band, the triple engine cluster (one bell
## snapped off and lying in the grass), the row of windows, the side hatch, the dorsal fin; the bow torn open
## where it ploughed in, earth heaped against it, a tree grown up through the hull.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")
const F = preload("res://game/art/family_art.gd")

# --- The wreck ------------------------------------------------------------------------------------------

const W := 276
const H := 124
const GROUND := 100       # image row of the ground line: the sprite's foot
const XS := 54            # stern flange (the engines hang off it, to the left)
const XN := 228           # torn-open bow end
const TOP := 40.0         # hull top at the stern; the bow end settled a little lower
const D := 68.0           # hull diameter: the bottom (TOP + D) is below the ground: the hull sits half sunk
const BX := 98.0          # breach on top (the tree comes up through it)
const BRX := 14.0
const BRY := 5.0
const BAND0 := 68         # the orange band (columns)
const BAND1 := 80
const WINDOWS := [110, 124, 138, 152, 166, 180, 194]
const VINE_WIN := [124, 194]
const HATCH_X := 204
const SEED := 4071

# where the people sit and the lantern stands (image columns on the hull top)
const SEAT_OLD := 146.0
const SEAT_KID := 186.0
const LANTERN_X := 166.0

static func _u(x: float) -> float:
	return clampf((x - XS) / float(XN - XS), 0.0, 1.0)

static func ground_y(_x: float) -> float:
	return float(GROUND)

## Top silhouette of the hull at image column x.
static func top_y(x: float) -> float:
	return TOP + 7.0 * _u(x)

static func breach_y() -> float:
	return top_y(BX) + 6.0

## Right edge of the hull at row y: the torn bow, jagged.
static func _end_x(y: int) -> int:
	return XN + roundi((Px.noise(0.0, y, SEED + 51, 2.0) - 0.5) * 10.0 + (Px.noise(3.0, y, SEED + 52, 7.0) - 0.5) * 8.0)

## Top of the earth heaped against the torn bow (image row), or GROUND where there is none.
static func heap_y(x: float) -> float:
	var peak := XN + 6.0
	var top := 72.0
	if x < XN - 10.0 or x > XN + 44.0:
		return float(GROUND)
	if x <= peak:
		var k := (x - (XN - 10.0)) / (peak - (XN - 10.0))
		return GROUND - (GROUND - top) * sin(k * PI * 0.5)
	var k2 := (x - peak) / 38.0
	return top + (GROUND - top) * k2 * (0.6 + 0.4 * k2)

## The hull as one image plus the lip (the hull in front of the breach, drawn again over the tree trunk).
static func wreck() -> Dictionary:
	var im := Px.img(W, H)
	var idx := PackedInt32Array()
	idx.resize(W * H)
	idx.fill(-1)
	_engines(im)
	# hull body: a lying cylinder lit by the moon from the top left; three plating tones; ordered dither
	for x in range(XS, XN + 8):
		var t := top_y(x)
		var u := _u(x)
		for y in range(ceili(t), GROUND + 2):
			if x > _end_x(y):
				continue
			var v := (y + 0.5 - t) / D
			var th := v * PI * 0.92
			var b := 0.78 * cos(th) + 0.42 * sin(th) - 0.10 * u
			b += _plate(x, v)
			b += (Px.noise(x, y, SEED, 5.0) - 0.5) * 0.08
			b += (Px.bayer(x, y) - 0.5) * 0.08
			var i := 0 if b < 0.40 else (1 if b < 0.63 else (2 if b < 0.86 else 3))
			idx[y * W + x] = i
			im.set_pixel(x, y, P.METAL[i])
		# the moon's cool rim along the top (the moon is up to the left): a solid lit row, a second one dithered,
		# stronger towards the stern
		var ty := ceili(t)
		if idx[ty * W + x] >= 0:
			im.set_pixel(x, ty, P.METAL[4])
		if idx[(ty + 1) * W + x] >= 0:
			im.set_pixel(x, ty + 1, P.METAL[4] if Px.bayer(x, ty + 1) < 0.62 - 0.35 * u else P.METAL[3])
		if idx[(ty + 2) * W + x] >= 1 and Px.bayer(x, ty + 2) < 0.30 - 0.22 * u:
			im.set_pixel(x, ty + 2, P.METAL[3])
	_flange(im, idx)
	# panel lines: two long seams and a vertical seam every 18 px, rivets lit beside them
	for x in range(XS + 4, XN - 4):
		var t := top_y(x)
		for fr: float in [0.30, 0.60]:
			var ys := roundi(t + D * fr)
			_shade(im, idx, x, ys, -1)
			_shade(im, idx, x, ys + 1, 1)
			if x % 5 == 0:
				_shade(im, idx, x, ys - 2, 1)
	var sx := XS + 18
	while sx < XN - 6:
		var t := top_y(sx)
		for y in range(ceili(t) + 2, GROUND + 1):
			_shade(im, idx, sx, y, -1)
			_shade(im, idx, sx + 1, y, 1)
			if (y - ceili(t)) % 5 == 3:
				_shade(im, idx, sx + 3, y, 1)
		sx += 18
	_orange(im, idx)
	# rust in small patches, worse low down; grime splashed up from the ground
	for x in range(XS, XN + 8):
		var t := top_y(x)
		for y in range(ceili(t) + 1, GROUND + 2):
			var i := idx[y * W + x]
			if i < 0 or in_band(x, y):
				continue
			var v := (y + 0.5 - t) / D
			var rn := Px.noise(x, y, SEED + 3, 3.0)
			var rt := 0.90 - 0.10 * v
			if rn > rt:
				var deep := rn > rt + 0.05
				im.set_pixel(x, y, (P.LEATHER[1] if deep else P.LEATHER[2]) if i >= 2 else (P.LEATHER[0] if deep else P.LEATHER[1]))
			elif v > 0.74 and Px.bayer(x, y) < (v - 0.74) * 4.0:
				im.set_pixel(x, y, P.METAL[0] if Px.noise(x, y, SEED + 5, 3.0) > 0.5 else P.DIRT[0])
	for wx in WINDOWS:
		_window(im, wx, roundi(top_y(wx) + D * 0.33), VINE_WIN.has(wx))
	_hatch(im)
	_fin(im)
	_mast(im)
	_breach(im, idx)
	_torn_end(im, idx)
	# moss along the top, grass blades above it, vines hanging down the side
	for x in range(XS, XN - 2):
		var t := top_y(x)
		var m := Px.noise(x, 0, SEED + 11, 7.0)
		var thick := clampi(int((m - 0.34) * 9.0), 0, 3)
		if absf(x - BX) < BRX + 2.0 or absf(x - SEAT_OLD) < 9.0 or absf(x - SEAT_KID) < 6.0 or absf(x - LANTERN_X) < 5.0:
			thick = mini(thick, 1)
		for d in thick:
			var y := ceili(t) + d
			if idx[y * W + x] >= 0:
				im.set_pixel(x, y, P.GRASS[3] if d == 0 else (P.GRASS[2] if d == 1 else P.GRASS[1]))
		if thick > 1 and Px.rand01(x, 5, SEED) > 0.55:
			Px.put(im, x, ceili(t) - 1, P.GRASS[2])
			if Px.rand01(x, 6, SEED) > 0.6:
				Px.put(im, x, ceili(t) - 2, P.GRASS[3])
		if thick > 0 and Px.rand01(x, 7, SEED) > 0.88 and absf(x - SEAT_OLD) > 12.0:
			var n := 6 + int(Px.rand01(x, 8, SEED) * 14.0)
			for k in n:
				var y := ceili(t) + thick + k
				var vx := x + roundi(sin((k + x) * 0.7) * 0.8)
				if y < GROUND - 2 and idx[y * W + vx] >= 0:
					im.set_pixel(vx, y, P.LEAF[2] if k % 3 == 0 else P.LEAF[1])
	_heap(im)
	_fallen_bell(im)
	Px.outline(im, P.INK)
	_mound(im)
	# the lip: everything below the breach's near edge, across the breach, drawn again over the trunk
	var lip := Px.img(W, H)
	var by := breach_y()
	for x in range(floori(BX - BRX - 3.0), ceili(BX + BRX + 4.0)):
		var dx := (x + 0.5 - BX) / (BRX + 1.5)
		var near := by + BRY * sqrt(maxf(1.0 - dx * dx, 0.0)) - 1.0
		for y in range(maxi(floori(near), 0), GROUND + 4):
			var c := im.get_pixel(x, y)
			if c.a > 0.5 and not (y < near + 2.0 and (c == P.INK or c == P.INK_SOFT)):
				lip.set_pixel(x, y, c)
	return {"img": im, "lip": lip}

static func _plate(x: int, v: float) -> float:
	var col := floori((x - XS) / 18.0)
	var row := 0 if v < 0.30 else (1 if v < 0.60 else 2)
	var r := Px.rand01(col, row, SEED + 61)
	return -0.08 if r < 0.33 else (0.06 if r > 0.70 else 0.0)

static func _shade(im: Image, idx: PackedInt32Array, x: int, y: int, d: int) -> void:
	if not Px.inside(im, x, y):
		return
	var i := idx[y * W + x]
	if i < 0:
		return
	im.set_pixel(x, y, P.METAL[clampi(i + d, 0, 4)])

## The window line: rows [x, y) of the orange band at image column x (the windows sit inside it).
static func band(x: float) -> Vector2i:
	var y0 := roundi(top_y(x) + D * 0.33)
	return Vector2i(y0 - 2, y0 + 8)

static func in_band(x: int, y: int) -> bool:
	if x < XS + 3 or x > XN - 4:
		return x >= BAND0 and x < BAND1
	var r := band(x)
	return (y >= r.x and y < r.y) or (x >= BAND0 and x < BAND1)

## The orange band round the hull at the window line (the family ship's colour from Shot A): one continuous stripe,
## faded by the years (the paint dithered towards a dull tan) and chipped to the metal in small flakes; the old
## vertical band round the stern done the same way.
static func _orange(im: Image, idx: PackedInt32Array) -> void:
	for x in range(XS + 3, XN - 3):
		var r := band(x)
		for y in range(r.x, r.y):
			var i := idx[y * W + x]
			if i < 0:
				continue
			_paint(im, x, y, i, y == r.x, y == r.y - 1)
	for x in range(BAND0, BAND1):
		for y in range(ceili(top_y(x)) + 1, GROUND + 2):
			var i := idx[y * W + x]
			if i < 0:
				continue
			_paint(im, x, y, i, x == BAND0, x == BAND1 - 1)

static func _paint(im: Image, x: int, y: int, i: int, lit_edge: bool, dark_edge: bool) -> void:
	var n := Px.noise(x, y, SEED + 7, 2.0)
	if n > 0.80:
		# a flake gone to the bare metal, its lower lip catching the light
		if Px.noise(x, y - 1, SEED + 7, 2.0) <= 0.80:
			im.set_pixel(x, y, P.METAL[mini(i + 1, 4)])
		return
	var k := mini(i + 1, 4)
	var c: Color = P.ROOF[k]
	if Px.bayer(x, y) < 0.30 + 0.25 * Px.noise(x, y, SEED + 8, 9.0):
		c = P.LEATHER[clampi(k - 1, 1, 3)]          # faded
	if lit_edge:
		c = P.ROOF[mini(k + 1, 4)] if Px.bayer(x, y) < 0.6 else c
	elif dark_edge or n > 0.74:
		c = P.ROOF[maxi(k - 1, 0)]
	im.set_pixel(x, y, c)

static func _flange(im: Image, idx: PackedInt32Array) -> void:
	# the stern ring the engines hang from: a raised collar, darker, lit on its top
	var t := top_y(XS)
	for x in range(XS - 3, XS + 3):
		for y in range(ceili(t) + 1, GROUND + 2):
			var v := (y + 0.5 - t) / D
			var b := 0.70 * cos(v * PI * 0.92) + 0.35 * sin(v * PI * 0.92) - 0.12 + (Px.bayer(x, y) - 0.5) * 0.1
			var i := 0 if b < 0.35 else (1 if b < 0.6 else 2)
			if x == XS + 2:
				i = 0
			im.set_pixel(x, y, P.METAL[i])
			if x >= XS:
				idx[y * W + x] = i
		Px.put(im, x, ceili(t), P.METAL[3])

## One engine bell, side-on: flared from the throat (tx, half-height th) to the mouth (mx, half-height mh).
static func _bell(im: Image, tx: float, mx: float, cy: float, th: float, mh: float, dark: float) -> void:
	for x in range(floori(mx), ceili(tx) + 1):
		var k := clampf((tx - x) / (tx - mx), 0.0, 1.0)
		var hh := th + (mh - th) * (0.35 * k + 0.65 * k * k)
		for y in range(floori(cy - hh), ceili(cy + hh)):
			var v := (y + 0.5 - (cy - hh)) / (2.0 * hh)
			var b := 0.95 - 1.15 * v - dark + (Px.bayer(x, y) - 0.5) * 0.14
			if (floori(tx) - x) % 7 == 3:
				b += 0.18                                  # cooling rings
			var i := 3 if b > 0.66 else (2 if b > 0.38 else (1 if b > 0.08 else 0))
			var c: Color = P.METAL[i]
			if k > 0.62 and v > 0.45 and Px.bayer(x, y) < (k - 0.62) * 2.2:
				c = P.LEATHER[0]                             # old scorch round the mouth
			Px.put(im, x, y, c)
	Px.ellipse(im, mx + 0.5, cy, 2.6, mh, P.METAL[1])
	Px.ellipse(im, mx + 0.2, cy, 1.6, mh - 1.5, P.INK)

static func _engines(im: Image) -> void:
	var cy := TOP + D * 0.5
	# far lower bell (behind), near lower bell (half sunk), the upper one snapped off at the throat
	_bell(im, XS - 3.0, XS - 25.0, cy + 7.0, 6.0, 12.0, 0.18)
	_bell(im, XS - 2.0, XS - 31.0, cy + 19.0, 7.0, 14.0, 0.0)
	var uy := cy - 17.0
	_bell(im, XS - 2.0, XS - 9.0, uy, 6.0, 7.0, 0.05)
	# the snapped edge: jagged, dark inside, a bent strip of metal hanging off it
	for y in range(floori(uy - 7.0), ceili(uy + 7.0)):
		var jx := XS - 9 - int(Px.rand01(y, 1, SEED + 71) * 3.0)
		for x in range(jx, XS - 6):
			Px.put(im, x, y, P.INK if y > floori(uy - 5.0) and y < ceili(uy + 5.0) else P.METAL[2])
	C._seg(im, Vector2(XS - 10, uy + 6), Vector2(XS - 14, uy + 12), P.METAL[2])
	C._seg(im, Vector2(XS - 11, uy + 6), Vector2(XS - 15, uy + 12), P.METAL[1])
	# mounting struts between the bells
	Px.rect(im, XS - 5, int(uy) + 7, 3, int(cy + 7.0 - uy) - 12, P.METAL[1])
	Px.rect(im, XS - 5, int(uy) + 7, 1, int(cy + 7.0 - uy) - 12, P.METAL[2])

## The bell that snapped off, lying on its side in the grass in front of the engines, mouth up, moss in it.
static func _fallen_bell(im: Image) -> void:
	var cx := 16.0
	var gy := GROUND + 6.0
	var pts := PackedVector2Array([Vector2(cx - 6, gy - 1), Vector2(cx + 6, gy - 1), Vector2(cx + 10, gy - 12),
		Vector2(cx - 10, gy - 12)])
	Px.poly(im, pts, P.METAL[1])
	for x in range(int(cx) - 9, int(cx) + 10):
		for y in range(int(gy) - 11, int(gy) - 1):
			if im.get_pixel(x, y).a > 0.5 and x < cx - 2 and Px.bayer(x, y) < 0.6:
				im.set_pixel(x, y, P.METAL[2])
	Px.rect(im, int(cx) - 6, int(gy) - 5, 12, 1, P.METAL[2])
	Px.ellipse(im, cx, gy - 12.0, 10.0, 2.6, P.METAL[2])
	Px.ellipse(im, cx, gy - 12.0, 8.5, 1.7, P.INK)
	Px.rect(im, int(cx) - 4, int(gy) - 13, 5, 1, P.GRASS[1])
	for k in 7:
		var x := int(cx) - 12 + k * 4
		Px.put(im, x, int(gy) - 1, P.GRASS[2])
		Px.put(im, x + 1, int(gy) - 2, P.GRASS[3])

static func _window(im: Image, x0: int, y0: int, vine: bool) -> void:
	# a rounded frame, dark glass, a glint; one cracked; vines growing out through some
	Px.rect(im, x0 + 1, y0, 5, 1, P.METAL[0])
	Px.rect(im, x0, y0 + 1, 7, 4, P.METAL[0])
	Px.rect(im, x0 + 1, y0 + 5, 5, 1, P.METAL[3])
	Px.rect(im, x0 + 1, y0 + 1, 5, 4, P.INK)
	Px.rect(im, x0 + 1, y0 + 1, 5, 1, P.INK_SOFT)
	if Px.rand01(x0, 1, SEED) > 0.35:
		Px.put(im, x0 + 4, y0 + 2, P.METAL[2])
	if Px.rand01(x0, 2, SEED) > 0.70:
		C._seg(im, Vector2(x0 + 1, y0 + 4), Vector2(x0 + 4, y0 + 1), P.METAL[1])
	if not vine:
		return
	# a vine comes out of the broken glass and hangs down the hull, a tendril climbs over the frame
	var x := x0 + 3
	var y := y0 + 3
	for k in 16:
		var vx := x + roundi(sin(k * 0.8) * 1.2)
		var vy := y + k
		if vy >= GROUND - 1:
			break
		Px.put(im, vx, vy, P.LEAF[1])
		if k % 3 == 1:
			Px.put(im, vx + (1 if k % 6 == 1 else -1), vy, P.LEAF[3])
			Px.put(im, vx + (2 if k % 6 == 1 else -2), vy - 1, P.LEAF[2])
	for k in 5:
		Px.put(im, x0 + 2 + k, y0 - 1 - (k % 2), P.LEAF[2] if k % 2 == 0 else P.LEAF[3])
	Px.put(im, x0 + 3, y0 + 2, P.LEAF[2])
	Px.put(im, x0 + 2, y0 + 3, P.LEAF[3])

## The side hatch: a rounded door standing ajar, a dark gap, a wheel, an orange warning bar, a step of earth.
static func _hatch(im: Image) -> void:
	var t := top_y(HATCH_X)
	var y0 := roundi(t + D * 0.27)
	var h := GROUND - y0 - 1
	Px.rect(im, HATCH_X - 1, y0 + 1, 13, h, P.METAL[0])
	Px.rect(im, HATCH_X, y0, 11, h + 1, P.METAL[0])
	Px.rect(im, HATCH_X + 1, y0 + 1, 9, h, P.INK)
	# the door, swung a little open: its panel shifted left of the frame, lit along its edge
	Px.rect(im, HATCH_X + 4, y0 + 2, 7, h - 1, P.METAL[2])
	Px.rect(im, HATCH_X + 4, y0 + 2, 1, h - 1, P.METAL[3])
	Px.rect(im, HATCH_X + 10, y0 + 2, 1, h - 1, P.METAL[1])
	Px.rect(im, HATCH_X + 5, y0 + 4, 5, 2, P.ROOF[3])
	Px.rect(im, HATCH_X + 5, y0 + 5, 5, 1, P.ROOF[2])
	Px.ellipse(im, HATCH_X + 7.5, y0 + h * 0.55, 2.0, 2.0, P.BRASS[1])
	Px.put(im, HATCH_X + 7, roundi(y0 + h * 0.55) - 1, P.BRASS[3])
	Px.rect(im, HATCH_X + 5, y0 + h - 4, 5, 1, P.METAL[1])
	Px.put(im, HATCH_X - 1, y0 + 4, P.METAL[2])        # hinges
	Px.put(im, HATCH_X - 1, y0 + h - 4, P.METAL[2])

## The dorsal fin at the stern, swept back, its tip snapped off.
static func _fin(im: Image) -> void:
	var t := top_y(60)
	var pts := PackedVector2Array([Vector2(90, t + 1), Vector2(60, t + 1), Vector2(51, t - 16), Vector2(55, t - 21),
		Vector2(58, t - 17), Vector2(62, t - 23), Vector2(66, t - 18), Vector2(70, t - 17)])
	Px.poly(im, pts, P.METAL[2])
	for x in range(50, 92):
		for y in range(int(t) - 24, int(t) + 1):
			if im.get_pixel(x, y) == P.METAL[2] and Px.bayer(x, y) < 0.35 and x < 64:
				im.set_pixel(x, y, P.METAL[1])
	C._seg(im, Vector2(70, t - 17), Vector2(90, t), P.METAL[4])
	C._seg(im, Vector2(68, t - 15), Vector2(86, t - 1), P.ROOF[3])
	C._seg(im, Vector2(51, t - 16), Vector2(60, t), P.METAL[1])
	C._seg(im, Vector2(62, t - 10), Vector2(76, t - 10), P.METAL[1])
	for x in range(51, 70):
		var y := int(t) - 16 - int(Px.rand01(x, 3, SEED) * 6.0)
		if im.get_pixel(x, y).a > 0.5 and im.get_pixel(x, y - 1).a < 0.5:
			Px.put(im, x, y, P.INK_SOFT)

## A bent antenna mast stub near the bow.
static func _mast(im: Image) -> void:
	var x := 216
	var t := roundi(top_y(x))
	Px.rect(im, x - 2, t - 1, 5, 2, P.METAL[1])
	Px.line(im, x, t - 1, x, t - 11, P.METAL[2])
	Px.line(im, x + 1, t - 1, x + 1, t - 10, P.METAL[1])
	Px.line(im, x, t - 11, x + 5, t - 14, P.METAL[2])
	Px.rect(im, x - 3, t - 7, 7, 1, P.METAL[3])
	Px.put(im, x + 5, t - 15, P.METAL[3])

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
					c = P.INK_SOFT
				if dy < -0.72 and r > 0.78:
					c = P.METAL[0]
				im.set_pixel(x, y, c)
				idx[y * W + x] = -2
			elif r < 1.2 and dy > -0.1:
				im.set_pixel(x, y, P.METAL[4] if dy > 0.6 and Px.bayer(x, y) < 0.5 else P.METAL[3])
	var petals := [
		[Vector2(BX - 13, by - 3), Vector2(BX - 7, by - 4), Vector2(BX - 15, by - 11)],
		[Vector2(BX + 4, by - 4), Vector2(BX + 10, by - 3), Vector2(BX + 13, by - 10)],
		[Vector2(BX - 16, by + 1), Vector2(BX - 13, by - 2), Vector2(BX - 23, by - 3)],
		[Vector2(BX + 14, by - 1), Vector2(BX + 16, by + 2), Vector2(BX + 23, by - 2)],
	]
	for pt in petals:
		var a: Vector2 = pt[0]
		var b: Vector2 = pt[1]
		var tip: Vector2 = pt[2]
		Px.poly(im, PackedVector2Array([a, b, tip]), P.METAL[2])
		C._seg(im, a, tip, P.METAL[4] if tip.y < by else P.METAL[3])
		C._seg(im, b, tip, P.METAL[1])

## The torn bow: a jagged open end, the dark inside with a deck and ribs, plates peeled outward, a cable hanging.
static func _torn_end(im: Image, idx: PackedInt32Array) -> void:
	var t := top_y(XN)
	var cx := XN - 2.0
	var cy := t + D * 0.40
	var ry := D * 0.36
	for y in range(int(cy - ry), int(cy + ry) + 1):
		for x in range(int(cx - 9.0), _end_x(y) + 1):
			var dx := (x + 0.5 - cx) / 7.0
			var dy := (y + 0.5 - cy) / ry
			if dx * dx + dy * dy < 1.0 or (x >= cx and absf(dy) < 0.96):
				if idx[y * W + x] < 0:
					continue
				Px.put(im, x, y, P.INK_SOFT if dy < -0.2 else P.INK)
			elif dx * dx + dy * dy < 1.35 and x < cx:
				Px.put(im, x, y, P.METAL[3])      # the lit cut edge of the plating
	var deck := roundi(cy + ry * 0.35)
	for x in range(int(cx - 5.0), int(cx + 6.0)):
		Px.put(im, x, deck, P.METAL[1])
	for rx in [cx - 3.0, cx + 2.0]:
		for y in range(int(cy - ry * 0.8), deck):
			if Px.bayer(int(rx), y) < 0.8:
				Px.put(im, int(rx), y, P.METAL[1])
	C._seg(im, Vector2(cx + 1, cy - ry * 0.7), Vector2(cx + 3, cy - ry * 0.2), P.INK_SOFT)
	C._seg(im, Vector2(cx + 3, cy - ry * 0.2), Vector2(cx + 2, cy + 2), P.METAL[0])
	var petals := [
		[Vector2(XN + 1, t + 2), Vector2(XN + 3, t + 8), Vector2(XN + 11, t - 1)],
		[Vector2(XN + 2, cy + ry * 0.2), Vector2(XN + 2, cy + ry * 0.5), Vector2(XN + 12, cy + ry * 0.25)],
		[Vector2(XN - 3, t + 1), Vector2(XN + 2, t + 1), Vector2(XN - 1, t - 6)],
	]
	for pt in petals:
		Px.poly(im, PackedVector2Array([pt[0], pt[1], pt[2]]), P.METAL[2])
		C._seg(im, pt[0], pt[2], P.METAL[3])
		C._seg(im, pt[1], pt[2], P.METAL[1])

## Earth heaped against the torn bow where the ship ploughed in, grass grown back over it, roots and clods.
static func _heap(im: Image) -> void:
	for x in range(XN - 10, XN + 45):
		if x >= W:
			break
		var top := heap_y(x) + (Px.noise(x, 0, SEED + 91, 4.0) - 0.5) * 2.0
		for y in range(floori(top), GROUND + 3):
			if not Px.inside(im, x, y):
				continue
			var n := Px.noise(x, y, SEED + 93, 3.0)
			var d := y - top
			var c: Color = P.DIRT[1] if n > 0.4 else (P.DIRT[0] if n < 0.2 else P.DIRT[2])
			if d < 2.0:
				c = P.GRASS[2] if d < 1.0 else P.GRASS[1]
			elif d < 5.0 and n > 0.55:
				c = P.GRASS[1]
			if x < XN + 8 and n > 0.72 and d > 6.0:
				c = P.METAL[1]                    # buried plating showing through
			im.set_pixel(x, y, c)
		if Px.rand01(x, 11, SEED) > 0.6:
			Px.put(im, x, floori(top) - 1, P.GRASS[3])
	for k in 8:
		var x := XN + 14 + int(Px.rand01(k, 1, SEED + 3) * 28.0)
		var y := int(heap_y(x)) + 4 + int(Px.rand01(k, 2, SEED + 3) * 6.0)
		Px.rect(im, x, y, 2, 1, P.DIRT[3])
		Px.put(im, x, y + 1, P.DIRT[0])

## Top row of the earth bank along the hull's foot at image column x: the hull is buried to about a sixth of its
## height; the bank is lower under the engines and dug down to a step at the hatch.
static func mound_top(x: float) -> float:
	var h := 9.0 + 5.0 * Px.noise(x, 0.0, SEED + 41, 13.0) + 1.6 * Px.noise(x, 0.0, SEED + 42, 4.0)
	if x < XS:
		h = lerpf(4.0, h, clampf((x - (XS - 30.0)) / 30.0, 0.0, 1.0))
	var dh := absf(x - (HATCH_X + 5.5))
	if dh < 11.0:
		h = lerpf(3.0, h, smoothstep(6.0, 11.0, dh))
	var top := GROUND - h
	if x > XN - 14.0:
		top = minf(top, heap_y(x))
	return top

## The earth the hull ploughed up and sank into, banked along its whole length, bulging out in front of it, grass
## grown back over its top, clods and stones in its face, moss climbing the plating above. Drawn after the outline
## so its foot melts into the ground (dithered) instead of being inked like a cut-out.
static func _mound(im: Image) -> void:
	for x in range(XS - 30, XN - 2):
		var top := mound_top(x)
		var ty := floori(top)
		var bot := GROUND + 4 + roundi(3.0 * Px.noise(x, 0.0, SEED + 44, 7.0))
		for y in range(ty, bot + 1):
			if not Px.inside(im, x, y):
				continue
			var d := y - ty
			var n := Px.noise(x, y, SEED + 43, 3.0)
			var c: Color
			if d == 0:
				c = P.GRASS[2] if Px.bayer(x, y) < 0.7 else P.GRASS[3]
			elif d == 1:
				c = P.GRASS[2] if n > 0.45 else P.GRASS[1]
			elif y < GROUND - 2:
				c = P.GRASS[1] if n > 0.40 else (P.DIRT[1] if n > 0.22 else P.DIRT[0])
				if n > 0.78:
					c = P.GRASS[2]
			else:
				# the face towards us, away from the moon: darker, earth showing through the grass
				c = P.GRASS[0] if n > 0.46 else (P.DIRT[0] if n > 0.25 else P.DIRT[1])
			var fade := float(y - (bot - 2)) / 3.0
			if fade > 0.0 and Px.bayer(x, y) < fade:
				continue
			im.set_pixel(x, y, c)
		# clods and stones in the bank's face
		if Px.rand01(x, 21, SEED) > 0.86:
			var cy := ty + 3 + int(Px.rand01(x, 22, SEED) * maxf(GROUND - ty - 2.0, 1.0))
			Px.put(im, x, cy, P.DIRT[3] if Px.rand01(x, 23, SEED) > 0.5 else P.METAL[2])
			Px.put(im, x, cy + 1, P.DIRT[0])
		# grass blades standing up above the bank
		if Px.rand01(x, 9, SEED) > 0.58:
			Px.put(im, x, ty - 1, P.GRASS[2])
			if Px.rand01(x, 10, SEED) > 0.62:
				Px.put(im, x, ty - 2, P.GRASS[3] if Px.rand01(x, 12, SEED) > 0.4 else P.GRASS[2])
		# moss creeping up the plating above the bank
		var mh := int(Px.noise(x, 1, SEED + 45, 5.0) * 8.0) - 2
		for k in mh:
			var y := ty - 1 - k
			if Px.inside(im, x, y) and im.get_pixel(x, y).a > 0.5 and Px.bayer(x, y) < 0.7 - k * 0.12:
				im.set_pixel(x, y, P.GRASS[1] if k < 2 else P.LEAF[1])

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
	# near arm: on the knee, then raised straight up past the head to point at the brightest star
	L = Px.img(cell, cell)
	match pose:
		"mid":
			C._arm(L, sf, c + Vector2(11, -9), cloth[2], P.SKIN[2], P.SKIN[3], c + Vector2(9, -2))
		"point":
			var h := c + Vector2(10, -21)
			C._arm(L, sf, h, cloth[2], P.SKIN[2], P.SKIN[3], c + Vector2(7, -11))
			Px.put(L, roundi(h.x), roundi(h.y) - 2, P.SKIN[3])      # the finger, straight up
			Px.put(L, roundi(h.x), roundi(h.y) - 3, P.SKIN[2])
			Px.put(L, roundi(h.x), roundi(h.y) - 4, P.SKIN[2])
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

# --- The child: the game's kid parts (smock, teal sash, kid head), seated, legs swinging; walking, climbing ---

const KID_SEAT := Vector2(15, 26)     # cell point that sits on the hull (after the flip: faces left)
const KID_FOOT := Vector2(15, 29)     # walk frames: foot point (after the flip)

## q: by (breath), blink, sw (shin swing -1..1), look (head 1 px up), up (hands on knees, face up)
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

## Walk frame i (0..5) of the child facing left (the game's own kid walk cycle, flipped).
static func child_walk(i: int) -> Image:
	var heads := {"open": F._head_kid(false), "blink": F._head_kid(true)}
	return Px.flipped(F._kid(heads, F._kid_walk(i)))

## Climb frame i (0..5): the game's kid hop, arms up, for scrambling up the torn edge (facing left).
static func child_climb(i: int) -> Image:
	var heads := {"open": F._head_kid(false), "blink": F._head_kid(true)}
	return Px.flipped(F._kid(heads, F._hop()[i]))

# --- A villager walking home with a lantern: the game's colonist and walk cycle ----------------------------

const MAN_FOOT := Vector2(24, 42)

static func villager_walk(i: int) -> Image:
	var heads := {"open": C._head_colonist(false), "blink": C._head_colonist(true)}
	return C._person("colonist", heads, C._walk_pose(i))

# --- The lantern on the hull between them, a small hand lantern, lamp posts along the street ------------------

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

const HAND_LANTERN_TOP := Vector2(3, 0)

static func hand_lantern() -> Image:
	var im := Px.img(7, 10)
	Px.put(im, 3, 0, P.METAL[2])
	Px.rect(im, 1, 1, 5, 1, P.BRASS[1])
	Px.rect(im, 1, 2, 5, 4, P.FIRE[3])
	Px.rect(im, 2, 3, 3, 2, P.FIRE[4])
	Px.put(im, 3, 3, P.WHITE)
	Px.rect(im, 1, 6, 5, 1, P.BRASS[1])
	Px.outline(im, P.INK)
	return im

const LAMP_FOOT := Vector2(3, 34)
const LAMP_LIGHT := Vector2(10, 12)

static func lamp_post() -> Image:
	var im := Px.img(15, 36)
	Px.rect(im, 2, 5, 3, 29, P.WOOD[2])                 # post
	Px.rect(im, 2, 5, 1, 29, P.WOOD[3])
	Px.rect(im, 4, 5, 1, 29, P.WOOD[1])
	Px.rect(im, 1, 31, 5, 4, P.WOOD[1])                 # foot block
	Px.rect(im, 1, 31, 5, 1, P.WOOD[2])
	Px.rect(im, 1, 5, 12, 2, P.WOOD[2])                 # arm, brace
	Px.rect(im, 1, 5, 12, 1, P.WOOD[3])
	Px.put(im, 5, 7, P.WOOD[1])
	Px.put(im, 6, 8, P.WOOD[1])
	Px.put(im, 10, 7, P.METAL[1])                       # hook
	Px.rect(im, 8, 8, 5, 2, P.BRASS[1])                 # hanging lantern
	Px.rect(im, 9, 8, 3, 1, P.BRASS[3])
	Px.rect(im, 8, 10, 5, 5, P.FIRE[3])
	Px.rect(im, 9, 11, 3, 3, P.FIRE[4])
	Px.put(im, 10, 11, P.WHITE)
	Px.rect(im, 8, 10, 1, 5, P.BRASS[1])
	Px.rect(im, 12, 10, 1, 5, P.BRASS[0])
	Px.rect(im, 8, 15, 5, 1, P.BRASS[1])
	Px.outline(im, P.INK)
	return im

## A puff of chimney smoke (grey, dithered edge, lit on its top left); alpha is set when it is drawn.
static func puff(r: int) -> Image:
	var s := r * 2 + 1
	var im := Px.img(s, s)
	for y in s:
		for x in s:
			var d := Vector2(x - r, y - r).length() / (r + 0.5)
			if d > 1.0 or (d > 0.7 and Px.bayer(x, y) > (1.0 - d) / 0.3):
				continue
			var lit := (x - r) + (y - r) < -r * 0.4
			im.set_pixel(x, y, P.STONE[4] if lit else P.STONE[3])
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
