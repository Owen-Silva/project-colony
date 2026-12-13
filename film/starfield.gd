extends Node2D
## Film only. Stars as fixed world directions projected through the 3D camera each frame (clean look, film-a6):
## crisp round dots of varied size with a slight glow, drawn from a soft radial texture at sub-pixel positions in
## output px (1920x1080). A few bright ones carry a short soft cross; placed glints breathe. Seeded, so every
## render matches.

const P = preload("res://game/art/palette.gd")

var lw := 1920.0
var lh := 1080.0
var tan_half := 0.364
var cam_f := Vector3(0, 0, -1)
var cam_r := Vector3(1, 0, 0)
var cam_u := Vector3(0, 1, 0)
var t := 0.0
var hide_px := Vector2(-9999, -9999)   # flash centre, output px (stars near it drown in the light)
var hide_r := 0.0

var dirs := PackedVector3Array()
var kind := PackedInt32Array()       # 0 dust, 1 dim, 2 mid, 3 bright, 4 brightest, 5 glint
var phase := PackedFloat32Array()
var size_j := PackedFloat32Array()   # per-star size jitter

var dot_tex: ImageTexture
var streak_h: ImageTexture
var streak_v: ImageTexture

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	dot_tex = _make_dot(64)
	streak_h = _make_streak(96, 12, false)
	streak_v = _make_streak(96, 12, true)

## A round star: a crisp disc (soft over about one texel at the drawn size) with a faint glow around it.
static func _make_dot(n: int) -> ImageTexture:
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var h := float(n) * 0.5
	for y in n:
		for x in n:
			var r := Vector2(float(x) + 0.5 - h, float(y) + 0.5 - h).length() / h
			var disc := 1.0 - smoothstep(0.26, 0.4, r)
			var glow := pow(maxf(1.0 - r, 0.0), 2.2) * 0.3
			img.set_pixel(x, y, Color(1, 1, 1, clampf(maxf(disc, glow), 0.0, 1.0)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## A soft flare streak: bright along the centre line, tapering to nothing at both ends.
static func _make_streak(l: int, w: int, vertical: bool) -> ImageTexture:
	var img := Image.create_empty(w if vertical else l, l if vertical else w, false, Image.FORMAT_RGBA8)
	for i in l:
		for j in w:
			var u := absf((float(i) + 0.5) / float(l) * 2.0 - 1.0)
			var v := absf((float(j) + 0.5) / float(w) * 2.0 - 1.0)
			var a := pow(1.0 - u, 2.0) * exp(-v * v * 9.0)
			if vertical:
				img.set_pixel(j, i, Color(1, 1, 1, a))
			else:
				img.set_pixel(i, j, Color(1, 1, 1, a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func setup(seed_v: int, band_n: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var bn := band_n.normalized()
	var total := 0
	while total < 5200:
		var d := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var b := absf(d.dot(bn))
		var k := 1
		var roll := rng.randf()
		if b < 0.16:
			# galactic band: many faint dust points
			k = 0 if roll < 0.78 else (1 if roll < 0.95 else 2)
		else:
			if roll < 0.55:
				continue
			k = 1 if roll < 0.9 else (2 if roll < 0.985 else 3)
		dirs.append(d)
		kind.append(k)
		phase.append(rng.randf() * TAU)
		size_j.append(rng.randf_range(0.8, 1.25))
		total += 1
	# a handful of named-bright stars
	for i in 7:
		dirs.append(Vector3(rng.randfn(), rng.randfn() * 0.6, rng.randfn()).normalized())
		kind.append(4 if i < 2 else 3)
		phase.append(rng.randf() * TAU)
		size_j.append(1.0)

## A few placed bright stars with soft twinkling cross glints, kind 5.
func add_glints(list: Array) -> void:
	for i in list.size():
		dirs.append((list[i] as Vector3).normalized())
		kind.append(5)
		phase.append(1.3 + float(i) * 2.1)
		size_j.append(1.0)

func _project(d: Vector3) -> Vector2:
	var z := d.dot(cam_f)
	if z < 0.3:
		return Vector2(-99, -99)
	var x := d.dot(cam_r) / z / (tan_half * lw / lh)
	var y := d.dot(cam_u) / z / tan_half
	return Vector2((x * 0.5 + 0.5) * lw, (-y * 0.5 + 0.5) * lh)

func _process(_dt: float) -> void:
	queue_redraw()

func _star(p: Vector2, s: float, c: Color) -> void:
	draw_texture_rect(dot_tex, Rect2(p - Vector2(s, s) * 0.5, Vector2(s, s)), false, c)

func _cross(p: Vector2, l: float, c: Color) -> void:
	var w := maxf(l * 0.09, 2.2)
	draw_texture_rect(streak_h, Rect2(p - Vector2(l, w) * 0.5, Vector2(l, w)), false, c)
	draw_texture_rect(streak_v, Rect2(p - Vector2(w, l * 0.8) * 0.5, Vector2(w, l * 0.8)), false, c)

func _draw() -> void:
	var dust := Color("#2a2846")
	var dim := P.METAL[1]
	var mid_c := P.ICE[1]
	var hi := P.ICE[3]
	var white := P.WHITE
	for i in dirs.size():
		var p := _project(dirs[i])
		if p.x < -8.0 or p.y < -8.0 or p.x >= lw + 8.0 or p.y >= lh + 8.0:
			continue
		if hide_r > 0.0 and p.distance_to(hide_px) < hide_r:
			continue
		var k := kind[i]
		var tw := sin(t * (0.9 + fmod(phase[i], 1.3)) + phase[i])
		var sj := size_j[i]
		match k:
			0:
				_star(p, 3.6 * sj, dust.lerp(dim, 0.25))
			1:
				_star(p, 4.4 * sj, dim.lerp(dust, 0.35 * maxf(-tw, 0.0)))
			2:
				_star(p, 5.6 * sj, mid_c.lerp(dim, 0.5 * maxf(-tw, 0.0)))
			3:
				_star(p, 7.5 * sj, white.lerp(hi, 0.5 + 0.5 * tw * 0.5))
			4:
				_star(p, 10.0, white)
				_cross(p, 22.0 + 4.0 * tw, Color(hi, 0.55))
			5:
				# glint: a bright core with a soft cross that breathes
				var g := 0.5 + 0.5 * sin(t * 2.3 + phase[i])
				_star(p, 10.0 + 2.0 * g, white)
				_cross(p, 26.0 + 22.0 * g, Color(hi, 0.5 + 0.35 * g))
