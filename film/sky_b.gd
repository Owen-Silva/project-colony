extends RefCounted
## Shot B's last beat: the night sky the old man points at ("Up there. Past the brightest one."), drawn in code in
## the game's pixel style. Deep blue-black in flat bands (a short ordered-dither step between bands, never a smooth
## gradient), a few hundred 1-px stars, a faint clumpy milky band with a dark lane, a low treeline along the bottom
## (the camera has just risen past the treetops), and ONE brightest star, warm white with a small 4-point twinkle,
## on the line of his finger. Shown at the close shot's zoom (S screen px per sky px) and dissolved in over the world
## with a Bayer pattern, top rows first (film/b_sky.gdshader). Stars with alpha < 1 twinkle (alpha = phase).

const Px = preload("res://game/art/px.gd")

const S := 6                       # screen px per sky px: the close shot's zoom, so the pixel size never changes
const FW := 320                    # the frame, in sky px (1920 x 1080 / S)
const FH := 180
const ORG := Vector2i(8, 4)        # the frame's top-left inside the image (a margin for the slow slide)
const W := FW + 16
const H := FH + 24
const STAR := Vector2i(158, 38)    # the brightest star (frame px): straight up the line of the old man's finger
const STAR_C := 7                  # its centre in the twinkle frames (15 x 15)
const SEED := 6113

# dark -> light, top of the sky -> the horizon
const BANDS := [Color("#04050c"), Color("#060812"), Color("#080b18"), Color("#0b0f20"), Color("#0e1428"),
	Color("#121a31"), Color("#16203a"), Color("#1b2643")]
const TREE := Color("#030409")
const TREE_RIM := Color("#0c1222")

static func _band(fy: float, x: int, y: int, lift: float) -> Color:
	var n := BANDS.size()
	var g := clampf(pow(clampf(fy, 0.0, 1.0), 1.25) * (n - 1) + lift, 0.0, n - 1.0)
	var i := mini(int(g), n - 1)
	var fr := g - i
	fr = clampf((fr - 0.5) * 2.4 + 0.5, 0.0, 1.0)        # mostly flat bands, a short dithered step between them
	if i < n - 1 and Px.bayer(x, y) < fr:
		i += 1
	return BANDS[i]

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
			var fx := float(x - ORG.x)
			var fy := float(y - ORG.y)
			var mw := _milky(fx, fy)
			mk[y * W + x] = mw
			var lift := 1.8 * mw + 0.35 * (Px.noise(fx, fy, SEED + 5, 46.0) - 0.5)
			im.set_pixel(x, y, _band(fy / float(FH), x, y, lift))
	# the treeline: round crowns and a few pines, a near-black silhouette with a dithered cool rim on top
	var tree := PackedByteArray()
	tree.resize(W * H)
	var rng := Px.rng(SEED, 1)
	var base := ORG.y + FH
	var cx := -6.0
	while cx < W + 8:
		var r := rng.randf_range(4.0, 9.5)
		var top := base - 2.0 - r * rng.randf_range(0.5, 1.3)
		if rng.randf() < 0.22:          # a pine: a stepped triangle
			var ph := rng.randi_range(9, 16)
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
		cx += rng.randf_range(5.0, 11.0)
	for y in range(base - 1, H):
		for x in W:
			tree[y * W + x] = 1
	for y in H:
		for x in W:
			if tree[y * W + x] == 0:
				continue
			var lit := (y > 0 and tree[(y - 1) * W + x] == 0) or (x > 0 and tree[y * W + x - 1] == 0 and y < base - 2)
			im.set_pixel(x, y, TREE_RIM if lit and Px.bayer(x, y) < 0.6 else TREE)
	# stars: a few hundred, most of them dim; fewer near the horizon; none on the trees, none near the brightest one
	var used := {}
	var placed := 0
	var tries := 0
	rng = Px.rng(SEED, 2)
	while placed < 330 and tries < 8000:
		tries += 1
		var x := rng.randi_range(0, W - 1)
		var y := rng.randi_range(0, H - 1)
		if not _star_ok(tree, used, x, y):
			continue
		var fy := float(y - ORG.y)
		if fy > 120.0 and rng.randf() < (fy - 120.0) / 70.0:
			continue
		var r := rng.randf()
		var c: Color
		if r < 0.56:
			c = Color(0.26, 0.30, 0.44)
		elif r < 0.86:
			c = Color(0.46, 0.51, 0.66)
		elif r < 0.97:
			c = Color(0.72, 0.76, 0.90)
		elif r < 0.985:
			c = Color(0.82, 0.70, 0.54)
		else:
			c = Color(0.56, 0.68, 0.96)
		if r >= 0.56 and rng.randf() < 0.42:
			c.a = 0.5 + 0.49 * rng.randf()           # this one twinkles; alpha is its phase
		im.set_pixel(x, y, c)
		used[Vector2i(x, y)] = true
		# a few of the bright ones get a dim cross (still far smaller than the brightest star's)
		if r >= 0.86 and r < 0.97 and rng.randf() < 0.16:
			for dd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q: Vector2i = Vector2i(x, y) + dd
				if q.x >= 0 and q.x < W and q.y >= 0 and q.y < H and tree[q.y * W + q.x] == 0:
					im.set_pixel(q.x, q.y, Color(0.18, 0.21, 0.33))
					used[q] = true
		placed += 1
	# the milky band's own dust of faint stars
	tries = 0
	while tries < 2600:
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
	if y < 1 or y >= H - 1 or x < 1 or x >= W - 1:
		return false
	if tree[y * W + x] != 0 or tree[(y + 1) * W + x] != 0 or tree[mini(y + 2, H - 1) * W + x] != 0:
		return false
	if Vector2(x - ORG.x - STAR.x, y - ORG.y - STAR.y).length() < 8.0:
		return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if used.has(Vector2i(x + dx, y + dy)):
				return false
	return true

## One twinkle frame of the brightest star (15 x 15, centre STAR_C): a white-hot core, a warm plus round it, and
## four arms of `arm` px that fade out pixel by pixel.
static func star(arm: int) -> Image:
	var im := Image.create(15, 15, false, Image.FORMAT_RGBA8)
	var c := STAR_C
	var warm := Color(1.0, 0.88, 0.62)
	im.set_pixel(c, c, Color(1.0, 0.98, 0.90))
	var fade := [1.0, 1.0, 0.85, 0.55, 0.32, 0.18, 0.10]
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		im.set_pixel(c + d.x, c + d.y, warm)
		for s in range(2, mini(arm, 6) + 1):
			var col := Color(warm.r, warm.g * 0.96, warm.b * 0.88, float(fade[s]))
			im.set_pixel(c + d.x * s, c + d.y * s, col)
	for d in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
		im.set_pixel(c + d.x, c + d.y, Color(1.0, 0.80, 0.52, 0.30))
	return im
