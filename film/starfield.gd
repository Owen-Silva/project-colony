extends Node2D
## Film only. Stars as fixed world directions projected through the 3D camera each frame and drawn as
## whole low-res pixels (this node is scaled by the film's pixel size). Seeded, so every render matches.

const P = preload("res://game/art/palette.gd")

var lw := 640.0
var lh := 360.0
var tan_half := 0.364
var cam_f := Vector3(0, 0, -1)
var cam_r := Vector3(1, 0, 0)
var cam_u := Vector3(0, 1, 0)
var t := 0.0
var hide_px := Vector2(-999, -999)   # flash centre (stars near it drown in the light)
var hide_r := 0.0

var dirs := PackedVector3Array()
var kind := PackedInt32Array()       # 0 dust, 1 dim, 2 mid, 3 bright, 4 brightest
var phase := PackedFloat32Array()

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
		total += 1
	# a handful of named-bright stars
	for i in 7:
		dirs.append(Vector3(rng.randfn(), rng.randfn() * 0.6, rng.randfn()).normalized())
		kind.append(4 if i < 2 else 3)
		phase.append(rng.randf() * TAU)

## A few placed bright stars with small twinkling cross glints (pass 3), kind 5.
func add_glints(list: Array) -> void:
	for i in list.size():
		dirs.append((list[i] as Vector3).normalized())
		kind.append(5)
		phase.append(1.3 + float(i) * 2.1)

func _project(d: Vector3) -> Vector2:
	var z := d.dot(cam_f)
	if z < 0.3:
		return Vector2(-1, -1)
	var x := d.dot(cam_r) / z / (tan_half * lw / lh)
	var y := d.dot(cam_u) / z / tan_half
	return Vector2(floorf((x * 0.5 + 0.5) * lw), floorf((-y * 0.5 + 0.5) * lh))

func _process(_dt: float) -> void:
	queue_redraw()

func _draw() -> void:
	var dust := Color("#2a2846")
	var dim := P.METAL[1]
	var mid_c := P.ICE[1]
	var hi := P.ICE[3]
	var white := P.WHITE
	for i in dirs.size():
		var p := _project(dirs[i])
		if p.x < 0 or p.y < 0 or p.x >= lw or p.y >= lh:
			continue
		if hide_r > 0.0 and p.distance_to(hide_px) < hide_r:
			continue
		var k := kind[i]
		var tw := sin(t * (0.9 + fmod(phase[i], 1.3)) + phase[i])
		match k:
			0:
				draw_rect(Rect2(p, Vector2.ONE), dust)
			1:
				draw_rect(Rect2(p, Vector2.ONE), dim if tw > -0.6 else dust)
			2:
				draw_rect(Rect2(p, Vector2.ONE), mid_c if tw > -0.3 else dim)
			3:
				draw_rect(Rect2(p, Vector2.ONE), white if tw > -0.2 else hi)
				var arm := mid_c if tw > 0.3 else dim
				for o in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
					draw_rect(Rect2(p + o, Vector2.ONE), arm)
			4:
				draw_rect(Rect2(p, Vector2.ONE), white)
				for o in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
					draw_rect(Rect2(p + o, Vector2.ONE), hi)
				for o in [Vector2(2, 0), Vector2(-2, 0), Vector2(0, 2), Vector2(0, -2)]:
					draw_rect(Rect2(p + o, Vector2.ONE), mid_c if tw > -0.4 else dim)
				for o in [Vector2(3, 0), Vector2(-3, 0)]:
					draw_rect(Rect2(p + o, Vector2.ONE), dim)
			5:
				# glint: white core, ICE cross whose arms breathe between 2 and 4 px, faint diagonal sparkle at peaks
				var g := 0.5 + 0.5 * sin(t * 2.3 + phase[i])
				var arm_n := 2 + int(round(g * 2.0))
				draw_rect(Rect2(p, Vector2.ONE), white)
				for s in range(1, arm_n + 1):
					var c := white if s == 1 else (hi if s == 2 else (mid_c if s == 3 else dim))
					for o in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
						draw_rect(Rect2(p + o * float(s), Vector2.ONE), c)
				if g > 0.75:
					for o in [Vector2(2, 2), Vector2(-2, 2), Vector2(2, -2), Vector2(-2, -2)]:
						draw_rect(Rect2(p + o, Vector2.ONE), dim)
