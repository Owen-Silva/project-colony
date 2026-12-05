extends RefCounted
## Pixel-art drawing toolkit on RGBA8 Images. Pure and deterministic: randomness only from the
## integer hash below or a RandomNumberGenerator seeded by the caller (never the global RNG / time).
## Coordinates are pixels, origin top-left. Every primitive clips to the image.
## Typical recipe: draw each part on its own layer (img), shade it (shaded_ellipse / edge_light),
## paste the layers back-to-front, then outline() the whole sprite once with P.INK.

const P = preload("res://game/art/palette.gd")
const LIGHT := Vector3(-0.55, -0.7, 0.62)   # top-left light, shared by every recipe

const _BAYER := [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

static func img(w: int, h: int) -> Image:
	return Image.create_empty(maxi(w, 1), maxi(h, 1), false, Image.FORMAT_RGBA8)

# --- Hash / noise ------------------------------------------------------------------------------

## 31-bit integer hash of three ints (own function so engine upgrades never change the art).
static func hash3(a: int, b: int, c: int) -> int:
	var h := (a * 374761393 + b * 668265263 + c * 2147483647) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return (h ^ (h >> 16)) & 0x7fffffff

static func rand01(a: int, b: int, c: int) -> float:
	return float(hash3(a, b, c) & 0xffff) / 65535.0

## Seeded RNG for a recipe. Same (name, variant) -> same art on every run.
static func rng(seed: int, variant: int = 0) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash3(seed, variant, 9137)
	r.state = hash3(variant, seed, 31)
	return r

## Smooth value noise in [0,1]; `cell` = feature size in px. `period` (px, 0 = none) makes it tile.
static func noise(x: float, y: float, seed: int, cell: float, period: int = 0) -> float:
	if period > 0:
		cell = float(period) / maxi(roundi(period / cell), 1)   # whole cells per period -> seamless
	var fx := x / cell
	var fy := y / cell
	var ix := floori(fx)
	var iy := floori(fy)
	var tx := fx - ix
	var ty := fy - iy
	tx = tx * tx * (3.0 - 2.0 * tx)
	ty = ty * ty * (3.0 - 2.0 * ty)
	var pc := roundi(period / cell) if period > 0 else 0
	var x1 := ix + 1
	var y1 := iy + 1
	var x0 := ix
	var y0 := iy
	if pc > 0:
		x0 = posmod(x0, pc); x1 = posmod(x1, pc); y0 = posmod(y0, pc); y1 = posmod(y1, pc)
	var a := rand01(x0, y0, seed)
	var b := rand01(x1, y0, seed)
	var c := rand01(x0, y1, seed)
	var d := rand01(x1, y1, seed)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), ty)

## Ordered-dither threshold in [0,1) for pixel (x, y).
static func bayer(x: int, y: int) -> float:
	return (_BAYER[(y & 3) * 4 + (x & 3)] + 0.5) / 16.0

# --- Pixel access --------------------------------------------------------------------------------

static func inside(im: Image, x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height()

static func put(im: Image, x: int, y: int, c: Color) -> void:
	if inside(im, x, y):
		if c.a >= 0.999:
			im.set_pixel(x, y, c)
		elif c.a > 0.0:
			im.set_pixel(x, y, im.get_pixel(x, y).blend(c))

static func get_a(im: Image, x: int, y: int) -> float:
	return im.get_pixel(x, y).a if inside(im, x, y) else 0.0

## Recolour only pixels that are already opaque (paint inside a silhouette).
static func tint(im: Image, x: int, y: int, c: Color) -> void:
	if inside(im, x, y) and im.get_pixel(x, y).a > 0.5:
		im.set_pixel(x, y, c)

# --- Shapes ---------------------------------------------------------------------------------------

static func rect(im: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	var r := Rect2i(x, y, w, h).intersection(Rect2i(0, 0, im.get_width(), im.get_height()))
	if r.size.x <= 0 or r.size.y <= 0:
		return
	if c.a >= 0.999:
		im.fill_rect(r, c)
	else:
		for yy in range(r.position.y, r.end.y):
			for xx in range(r.position.x, r.end.x):
				put(im, xx, yy, c)

## Filled ellipse centred on (cx, cy) in pixel units (use .5 centres for odd sizes).
static func ellipse(im: Image, cx: float, cy: float, rx: float, ry: float, c: Color) -> void:
	if rx <= 0.0 or ry <= 0.0:
		return
	for y in range(floori(cy - ry), ceili(cy + ry) + 1):
		var dy := (y + 0.5 - cy) / ry
		if absf(dy) > 1.0:
			continue
		var hw := rx * sqrt(1.0 - dy * dy)
		var x0 := roundi(cx - hw)
		var x1 := roundi(cx + hw)
		if x1 > x0:
			rect(im, x0, y, x1 - x0, 1, c)

## Cel-shaded pseudo-sphere: tones picked from `ramp` by a top-left light. lo/hi limit the ramp
## indices used (hi = -1 -> last). `dither` adds a 1-step ordered dither on tone boundaries.
static func shaded_ellipse(im: Image, cx: float, cy: float, rx: float, ry: float, ramp: Array,
		lo: int = 0, hi: int = -1, dither: bool = false, flat: float = 0.35) -> void:
	if hi < 0:
		hi = ramp.size() - 1
	var l := LIGHT.normalized()
	var steps := hi - lo + 1
	for y in range(floori(cy - ry), ceili(cy + ry) + 1):
		for x in range(floori(cx - rx), ceili(cx + rx) + 1):
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := nx * nx + ny * ny
			if r2 > 1.0 or not inside(im, x, y):
				continue
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + flat).normalized()
			var s := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			var f := s * steps
			var i := int(f)
			if dither and f - i > 0.75 and bayer(x, y) < (f - i - 0.75) * 4.0:
				i += 1
			im.set_pixel(x, y, ramp[clampi(lo + i, lo, hi)])

static func poly(im: Image, pts: PackedVector2Array, c: Color) -> void:
	if pts.size() < 3:
		return
	var ymin := INF
	var ymax := -INF
	for p in pts:
		ymin = minf(ymin, p.y); ymax = maxf(ymax, p.y)
	for y in range(floori(ymin), ceili(ymax) + 1):
		var sy := y + 0.5
		var xs: Array[float] = []
		for i in pts.size():
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			if (a.y <= sy and b.y > sy) or (b.y <= sy and a.y > sy):
				xs.append(a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x))
		xs.sort()
		for k in range(0, xs.size() - 1, 2):
			var x0 := roundi(xs[k])
			var x1 := roundi(xs[k + 1])
			if x1 > x0:
				rect(im, x0, y, x1 - x0, 1, c)

static func line(im: Image, x0: int, y0: int, x1: int, y1: int, c: Color, w: int = 1) -> void:
	var dx := absi(x1 - x0)
	var dy := -absi(y1 - y0)
	var sx := 1 if x0 < x1 else -1
	var sy := 1 if y0 < y1 else -1
	var err := dx + dy
	while true:
		if w <= 1:
			put(im, x0, y0, c)
		else:
			rect(im, x0 - (w - 1) / 2, y0 - (w - 1) / 2, w, w, c)
		if x0 == x1 and y0 == y1:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy; x0 += sx
		if e2 <= dx:
			err += dx; y0 += sy

# --- Passes ---------------------------------------------------------------------------------------

## 1 px outline in the transparent pixels around the silhouette (4-neighbour; `corners` = 8).
static func outline(im: Image, ink: Color = P.INK, corners: bool = false) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var src := im.duplicate() as Image
	for y in h:
		for x in w:
			if src.get_pixel(x, y).a > 0.5:
				continue
			var hit := get_a(src, x - 1, y) > 0.5 or get_a(src, x + 1, y) > 0.5 \
				or get_a(src, x, y - 1) > 0.5 or get_a(src, x, y + 1) > 0.5
			if not hit and corners:
				hit = get_a(src, x - 1, y - 1) > 0.5 or get_a(src, x + 1, y - 1) > 0.5 \
					or get_a(src, x - 1, y + 1) > 0.5 or get_a(src, x + 1, y + 1) > 0.5
			if hit:
				im.set_pixel(x, y, ink)

## Edge lighting on a layer: opaque pixels whose up/left neighbour is empty get `hi`,
## those whose down/right neighbour is empty get `lo` (pass Color(0,0,0,0) to skip one).
static func edge_light(im: Image, hi: Color, lo: Color) -> void:
	var src := im.duplicate() as Image
	for y in im.get_height():
		for x in im.get_width():
			if src.get_pixel(x, y).a < 0.5:
				continue
			if lo.a > 0.0 and (get_a(src, x, y + 1) < 0.5 or get_a(src, x + 1, y) < 0.5):
				im.set_pixel(x, y, lo)
			elif hi.a > 0.0 and (get_a(src, x, y - 1) < 0.5 or get_a(src, x - 1, y) < 0.5):
				im.set_pixel(x, y, hi)

## Alpha-blend `src` onto `dst` at (x, y).
static func paste(dst: Image, src: Image, x: int, y: int) -> void:
	dst.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i(x, y))

static func flipped(im: Image) -> Image:
	var c := im.duplicate() as Image
	c.flip_x()
	return c

## Soft ground shadow ellipse (two nested ellipses, SHADOW colour).
static func ground_shadow(im: Image, cx: float, cy: float, rx: float, ry: float) -> void:
	var s := P.SHADOW
	ellipse(im, cx, cy, rx, ry, Color(s.r, s.g, s.b, s.a * 0.55))
	ellipse(im, cx, cy, rx * 0.72, ry * 0.7, Color(s.r, s.g, s.b, s.a * 0.6))

# --- Utilities ------------------------------------------------------------------------------------

static func scaled(im: Image, k: int) -> Image:
	var c := im.duplicate() as Image
	c.resize(im.get_width() * k, im.get_height() * k, Image.INTERPOLATE_NEAREST)
	return c

## Lay frames out left-to-right, wrapping after `cols` (for previews/dumps).
static func sheet(frames: Array, cols: int = 8, pad: int = 2, bg: Color = Color(0, 0, 0, 0)) -> Image:
	if frames.is_empty():
		return img(1, 1)
	var fw := 0
	var fh := 0
	for f: Image in frames:
		fw = maxi(fw, f.get_width()); fh = maxi(fh, f.get_height())
	var n := frames.size()
	var c := mini(cols, n)
	var rows := ceili(float(n) / c)
	var out := img(c * (fw + pad) + pad, rows * (fh + pad) + pad)
	out.fill(bg)
	for i in n:
		paste(out, frames[i], pad + (i % c) * (fw + pad), pad + (i / c) * (fh + pad))
	return out

## MD5 hex of an Image's size + bytes (determinism tests).
static func digest(im: Image) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(("%dx%d" % [im.get_width(), im.get_height()]).to_utf8_buffer())
	ctx.update(im.get_data())
	return ctx.finish().hex_encode()
