extends RefCounted
## Shot B's last beat: the night sky the old man points at ("Up there. Past the brightest one."), drawn in code in
## the game's pixel style at the close shot's finer zoom. Deep blue-black in a smooth, clean gradient (no dither),
## a soft moon halo off the top-left corner (the moon itself stays out of frame: nothing outshines the brightest
## star), a few hundred small stars, a faint clumpy milky band with a dark lane, a low treeline along the bottom (the
## camera has just risen past the treetops) with a clean cool rim, and ONE brightest star, warm white with a 4-point
## twinkle, on the line of his finger. Shown at S screen px per sky px and swept in over the world top-down behind a
## soft alpha front (film/b_sky.gdshader). Stars with alpha < 1 twinkle (alpha = phase). Layout is authored in the
## old half-resolution frame (320 x 180; `_o`) so B_4's composition is kept.

const Px = preload("res://game/art/px.gd")

const S := 3                       # screen px per sky px: the close shot's zoom, so the pixel size never changes
const FW := 640                    # the frame, in sky px (1920 x 1080 / S)
const FH := 360
const ORG := Vector2i(16, 8)       # the frame's top-left inside the image (a margin for the slow slide)
const W := FW + 32
const H := FH + 48
const STAR := Vector2i(317, 77)    # the brightest star (frame px): straight up the line of the old man's finger
const STAR_C := 13                 # its centre in the twinkle frames (27 x 27)
const SEED := 6113
const MOON := Vector2(-14.0, -22.0)   # the off-frame moon (old frame px), for the halo

# dark -> light, top of the sky -> the horizon
const BANDS := [Color("#04050c"), Color("#060812"), Color("#080b18"), Color("#0b0f20"), Color("#0e1428"),
	Color("#121a31"), Color("#16203a"), Color("#1b2643")]
const TREE := Color("#030409")
const TREE_RIM := Color("#0c1222")
const TREE_RIM2 := Color("#070a14")

## A smooth gradient through the bands (fy 0..1 down the frame, `lift` in bands).
static func _band(fy: float, lift: float) -> Color:
	var n := BANDS.size()
	var g := clampf(pow(clampf(fy, 0.0, 1.0), 1.25) * (n - 1) + lift, 0.0, n - 1.0)
	var i := mini(int(g), n - 2)
	var fr := clampf(g - i, 0.0, 1.0)
	return (BANDS[i] as Color).lerp(BANDS[i + 1], fr)

## The milky band's strength (0..1) at frame px (fx, fy): rising from the lower left to the upper right, well below
## the brightest star, clumpy, with a dark lane down its middle.
static func _milky(fx: float, fy: float) -> float:
	var a := Vector2(-30.0, 178.0)
	var d := (Vector2(350.0, 22.0) - a).normalized()
	var p := Vector2(fx, fy) - a
	var along := p.dot(d)
	var off := p.x * d.y - p.y * d.x
	var wob := 7.0 * (Px.noise(along, 0.0, SEED + 1, 70.0) - 0.5)
	var hw := 14.0 + 8.0 * Px.noise(along, 3.0, SEED + 2, 50.0)
	var u := absf(off - wob) / hw
	if u >= 1.0:
		return 0.0
	var core := 1.0 - u * u
	var clump := 0.40 + 0.80 * Px.noise(fx, fy, SEED + 3, 8.0)
	var lane_at := wob + 2.0 + 4.0 * (Px.noise(along, 7.0, SEED + 4, 34.0) - 0.5)
	var lane := 1.0 - 0.75 * maxf(0.0, 1.0 - absf(off - lane_at) / 2.6)
	return clampf(core * clump * lane, 0.0, 1.0)

## The sky image (W x H, RGBA8): the frame sits at ORG.
static func sky() -> Image:
	var im := Image.create(W, H, false, Image.FORMAT_RGBA8)
	var mk := PackedFloat32Array()
	mk.resize(W * H)
	for y in H:
		for x in W:
			var fx := float(x - ORG.x) * 0.5          # old frame px
			var fy := float(y - ORG.y) * 0.5
			var mw := _milky(fx, fy)
			mk[y * W + x] = mw
			var md := Vector2(fx, fy).distance_to(MOON)
			var halo := 7.0 * exp(-md / 34.0)
			var lift := 1.8 * mw + 0.35 * (Px.noise(fx, fy, SEED + 5, 46.0) - 0.5) + halo
			im.set_pixel(x, y, _band(fy / 180.0, lift))
	# the treeline: round crowns and a few pines, a near-black silhouette with a clean cool rim on top
	var tree := PackedByteArray()
	tree.resize(W * H)
	var rng := Px.rng(SEED, 1)
	var base := ORG.y + FH
	var cx := -12.0
	while cx < W + 16:
		var r := rng.randf_range(4.0, 9.5) * 2.0
		var top := base - 4.0 - r * rng.randf_range(0.5, 1.3)
		if rng.randf() < 0.22:          # a pine: a stepped triangle
			var ph := rng.randi_range(9, 16) * 2
			var px0 := int(cx)
			for k in ph:
				var hwid := int(k * 0.32) + 1
				for xx in range(px0 - hwid, px0 + hwid + 1):
					var yy := base - ph + k
					if xx >= 0 and xx < W and yy >= 0 and yy < H:
						tree[yy * W + xx] = 1
		else:
			for yy in range(int(top - r), H):
				for xx in range(int(cx - r - 1), int(cx + r + 2)):
					if xx < 0 or xx >= W or yy < 0:
						continue
					var dx := (xx - cx) / r
					var dy := (yy - top) / (r * 0.85)
					if dx * dx + dy * dy <= 1.0 or (yy >= top and absf(xx - cx) <= r * 0.8):
						tree[yy * W + xx] = 1
		cx += rng.randf_range(5.0, 11.0) * 2.0
	for y in range(base - 2, H):
		for x in W:
			tree[y * W + x] = 1
	for y in H:
		for x in W:
			if tree[y * W + x] == 0:
				continue
			var up1 := y > 0 and tree[(y - 1) * W + x] == 0
			var up2 := y > 1 and tree[(y - 2) * W + x] == 0
			var side := y < base - 4 and ((x > 0 and tree[y * W + x - 1] == 0) or (x < W - 1 and tree[y * W + x + 1] == 0))
			im.set_pixel(x, y, TREE_RIM if up1 else (TREE_RIM2 if up2 or side else TREE))
	# stars: a few hundred, most of them dim; fewer near the horizon; none on the trees, none near the brightest one.
	# Placed on the old half-res grid (B_4's field) and dropped onto one of each 2 x 2 block's pixels.
	var used := {}
	var placed := 0
	var tries := 0
	rng = Px.rng(SEED, 2)
	while placed < 330 and tries < 8000:
		tries += 1
		var ox := rng.randi_range(0, (W >> 1) - 1)
		var oy := rng.randi_range(0, (H >> 1) - 1)
		var x := ox * 2 + (1 if Px.rand01(ox, oy, SEED + 30) < 0.5 else 0)
		var y := oy * 2 + (1 if Px.rand01(ox, oy, SEED + 31) < 0.5 else 0)
		if not _star_ok(tree, used, x, y):
			continue
		var fy := float(y - ORG.y) * 0.5
		if fy > 120.0 and rng.randf() < (fy - 120.0) / 70.0:
			continue
		var r := rng.randf()
		var c: Color
		if r < 0.56:
			c = Color(0.30, 0.34, 0.50)
		elif r < 0.86:
			c = Color(0.52, 0.57, 0.74)
		elif r < 0.97:
			c = Color(0.80, 0.84, 0.97)
		elif r < 0.985:
			c = Color(0.90, 0.77, 0.58)
		else:
			c = Color(0.62, 0.74, 1.0)
		if r >= 0.56 and rng.randf() < 0.42:
			c.a = 0.5 + 0.49 * rng.randf()           # this one twinkles; alpha is its phase
		im.set_pixel(x, y, c)
		used[Vector2i(x, y)] = true
		# a few of the bright ones get a dim cross (still far smaller than the brightest star's)
		if r >= 0.86 and r < 0.97 and rng.randf() < 0.16:
			for dd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q: Vector2i = Vector2i(x, y) + dd
				if q.x >= 0 and q.x < W and q.y >= 0 and q.y < H and tree[q.y * W + q.x] == 0:
					im.set_pixel(q.x, q.y, Color(0.22, 0.25, 0.38))
					used[q] = true
		placed += 1
	# the finer pixel's own field: faint pinpricks between them
	tries = 0
	placed = 0
	while placed < 220 and tries < 6000:
		tries += 1
		var x := rng.randi_range(0, W - 1)
		var y := rng.randi_range(0, H - 1)
		if not _star_ok(tree, used, x, y):
			continue
		var fy := float(y - ORG.y) * 0.5
		if fy > 110.0 and rng.randf() < (fy - 110.0) / 60.0:
			continue
		im.set_pixel(x, y, Color(0.20, 0.23, 0.35))
		used[Vector2i(x, y)] = true
		placed += 1
	# the milky band's own dust of faint stars
	tries = 0
	while tries < 7000:
		tries += 1
		var x := rng.randi_range(0, W - 1)
		var y := rng.randi_range(0, H - 1)
		var mw := mk[y * W + x]
		if mw <= 0.05 or rng.randf() > mw * 0.55 or not _star_ok(tree, used, x, y):
			continue
		im.set_pixel(x, y, Color(0.22, 0.26, 0.38) if rng.randf() < 0.7 else Color(0.34, 0.38, 0.52))
		used[Vector2i(x, y)] = true
	return im

static func _star_ok(tree: PackedByteArray, used: Dictionary, x: int, y: int) -> bool:
	if y < 1 or y >= H - 3 or x < 1 or x >= W - 1:
		return false
	for k in range(0, 5):
		if tree[mini(y + k, H - 1) * W + x] != 0:
			return false
	if Vector2(x - ORG.x - STAR.x, y - ORG.y - STAR.y).length() < 16.0:
		return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if used.has(Vector2i(x + dx, y + dy)):
				return false
	return true

## One twinkle frame of the brightest star (27 x 27, centre STAR_C): a white-hot round core (5 px across), a soft warm
## glow round it that fades out smoothly over 8 px, and four 1-px arms of `arm` px that fade out pixel by pixel.
## Every layer is composited per pixel (no dither): the glow, then the arms, then the core on top.
static func star(arm: int) -> Image:
	var n := STAR_C * 2 + 1
	var im := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c := STAR_C
	var warm := Color(1.0, 0.88, 0.62)
	for dy in range(-c, c + 1):
		for dx in range(-c, c + 1):
			var rr := Vector2(dx, dy).length()
			var px := Color(0, 0, 0, 0)
			# the wide soft glow (faint, warm) and the tighter warm halo
			if rr <= 8.0:
				var g := 1.0 - rr / 8.0
				px = _over(px, Color(1.0, 0.76, 0.48, 0.26 * g * g))
			if rr <= 4.6:
				var h := 1.0 - smoothstep(1.5, 4.6, rr)
				px = _over(px, Color(1.0, 0.82, 0.55, 0.42 * h))
			# the four arms
			var s := maxi(absi(dx), absi(dy))
			if (dx == 0 or dy == 0) and s >= 3 and s <= mini(arm, c):
				px = _over(px, Color(warm.r, warm.g * 0.96, warm.b * 0.88, clampf(1.18 - 0.09 * s, 0.06, 1.0)))
			# the core: white-hot centre, a warm-white disc, a warm rim
			if rr < 0.5:
				px = Color(1.0, 0.99, 0.94)
			elif rr < 1.5:
				px = _over(px, Color(1.0, 0.97, 0.87) if rr < 1.1 else Color(1.0, 0.93, 0.76))
			elif rr < 2.1:
				px = _over(px, warm)
			elif rr < 2.3:
				px = _over(px, Color(warm.r, warm.g, warm.b, 0.55))
			if px.a > 0.0:
				im.set_pixel(c + dx, c + dy, px)
	return im

## `src` over `dst` (straight alpha).
static func _over(dst: Color, src: Color) -> Color:
	var a := src.a + dst.a * (1.0 - src.a)
	if a <= 0.0:
		return Color(0, 0, 0, 0)
	var k := dst.a * (1.0 - src.a)
	return Color((src.r * src.a + dst.r * k) / a, (src.g * src.a + dst.g * k) / a, (src.b * src.a + dst.b * k) / a, a)
