extends Node2D
## Film only. Slow dust and a few tumbling debris chips drifting close to the camera, projected through the 3D
## camera each frame (clean look, film-a6): soft round motes and small elongated chips with an INK underside,
## drawn at sub-pixel positions in output px (1920x1080). While the flash burns, a share of them catch its light.
## Seeded.

const P = preload("res://game/art/palette.gd")

var lw := 1920.0
var lh := 1080.0
var tan_half := 0.364
var cam_pos := Vector3.ZERO
var cam_b := Basis()
var t := 0.0
var lit := 0.0                       # flash light on the near side (0..1)

var pos := PackedVector3Array()
var vel := PackedVector3Array()
var kind := PackedInt32Array()       # 0 dust, 1 debris chip
var spin := PackedFloat32Array()

var dot_tex: ImageTexture
var chip_tex: ImageTexture

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	dot_tex = _make_dot(32)
	chip_tex = _make_chip(32, 12)

static func _make_dot(n: int) -> ImageTexture:
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var h := float(n) * 0.5
	for y in n:
		for x in n:
			var r := Vector2(float(x) + 0.5 - h, float(y) + 0.5 - h).length() / h
			img.set_pixel(x, y, Color(1, 1, 1, 1.0 - smoothstep(0.45, 1.0, r)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## A rounded sliver (a capsule), soft over about a texel at its drawn size.
static func _make_chip(l: int, w: int) -> ImageTexture:
	var img := Image.create_empty(l, w, false, Image.FORMAT_RGBA8)
	var hl := float(l) * 0.5
	var hw := float(w) * 0.5
	for y in w:
		for x in l:
			var px := absf(float(x) + 0.5 - hl)
			var py := absf(float(y) + 0.5 - hw)
			var dx := maxf(px - (hl - hw), 0.0)
			var r := Vector2(dx, py).length() / hw
			img.set_pixel(x, y, Color(1, 1, 1, 1.0 - smoothstep(0.7, 1.0, r)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func setup(seed_v: int, n: int, lo: Vector3, hi: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	for i in n:
		pos.append(Vector3(rng.randf_range(lo.x, hi.x), rng.randf_range(lo.y, hi.y), rng.randf_range(lo.z, hi.z)))
		vel.append(Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(-0.12, 0.12), rng.randf_range(-0.3, 0.2)))
		kind.append(1 if rng.randf() < 0.15 else 0)
		spin.append(rng.randf_range(0.0, TAU))

func _process(_dt: float) -> void:
	queue_redraw()

func _draw() -> void:
	var f := -cam_b.z
	var r := cam_b.x
	var u := cam_b.y
	var aspect := lw / lh
	for i in pos.size():
		var p := pos[i] + vel[i] * t
		var d := p - cam_pos
		var z := d.dot(f)
		if z < 1.2 or z > 16.0:
			continue
		var x := d.dot(r) / z / (tan_half * aspect)
		var y := d.dot(u) / z / tan_half
		if absf(x) > 1.02 or absf(y) > 1.02:
			continue
		var sp := Vector2((x * 0.5 + 0.5) * lw, (-y * 0.5 + 0.5) * lh)
		var c: Color = P.METAL[3] if z < 5.0 else (P.METAL[2] if z < 10.0 else P.METAL[1])
		if lit > 0.5 and i % 3 == 0:
			c = P.FIRE[2] if z < 6.0 else P.FIRE[1]
		if kind[i] == 0:
			var s := 4.2 if z < 3.0 else (3.2 if z < 8.0 else 2.6)
			draw_texture_rect(dot_tex, Rect2(sp - Vector2(s, s) * 0.5, Vector2(s, s)), false, c)
		else:
			# a chip: a small sliver, turning slowly, with an INK underside so it reads against bright hulls
			var ph := spin[i] + t * 1.3
			var l := 9.0 if z < 5.0 else 6.5
			var w := 3.0 if z < 5.0 else 2.4
			var cc: Color = P.METAL[3] if z < 6.0 else P.METAL[2]
			if lit > 0.5:
				cc = P.FIRE[3]
			var ang := ph * 0.5
			var off := Vector2(-sin(ang), cos(ang)) * w * 0.45
			draw_set_transform(sp + off, ang, Vector2.ONE)
			draw_texture_rect(chip_tex, Rect2(-l * 0.5, -w * 0.5, l, w), false, P.INK)
			draw_set_transform(sp, ang, Vector2.ONE)
			draw_texture_rect(chip_tex, Rect2(-l * 0.5, -w * 0.5, l, w * 0.85), false, cc)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
