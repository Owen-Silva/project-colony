extends Node2D
## Film only. Slow dust and a few tumbling debris chips drifting close to the camera, projected through the 3D
## camera each frame and drawn as whole low-res pixels (this node is scaled by the film's pixel size). Seeded.

const P = preload("res://game/art/palette.gd")

var lw := 960.0
var lh := 540.0
var tan_half := 0.364
var cam_pos := Vector3.ZERO
var cam_b := Basis()
var t := 0.0
var lit := 0.0                       # flash light on the near side (0..1)

var pos := PackedVector3Array()
var vel := PackedVector3Array()
var kind := PackedInt32Array()       # 0 dust, 1 debris chip
var spin := PackedFloat32Array()

func setup(seed_v: int, n: int, lo: Vector3, hi: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	for i in n:
		pos.append(Vector3(rng.randf_range(lo.x, hi.x), rng.randf_range(lo.y, hi.y), rng.randf_range(lo.z, hi.z)))
		vel.append(Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(-0.12, 0.12), rng.randf_range(-0.3, 0.2)))
		kind.append(1 if rng.randf() < 0.12 else 0)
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
		if absf(x) > 1.0 or absf(y) > 1.0:
			continue
		var sx := floorf((x * 0.5 + 0.5) * lw)
		var sy := floorf((-y * 0.5 + 0.5) * lh)
		var c: Color = P.METAL[2] if z < 4.0 else (P.METAL[1] if z < 9.0 else P.MOUNTAIN[1])
		if lit > 0.5 and i % 3 == 0:
			c = P.FIRE[2] if z < 6.0 else P.FIRE[1]
		if kind[i] == 0:
			var s := 2.0 if z < 3.0 else 1.0
			draw_rect(Rect2(sx, sy, s, s), c)
		else:
			# a chip: a 2-3 px sliver with an INK edge, turning slowly
			var ph := spin[i] + t * 1.3
			var l := 3.0 if z < 5.0 else 2.0
			var cc: Color = P.METAL[3] if z < 6.0 else P.METAL[2]
			if lit > 0.5:
				cc = P.FIRE[3]
			if sin(ph) > 0.0:
				draw_rect(Rect2(sx, sy, l, 1), cc)
				draw_rect(Rect2(sx, sy + 1, l, 1), P.INK)
			else:
				draw_rect(Rect2(sx, sy, 1, l), cc)
				draw_rect(Rect2(sx + 1, sy, 1, l), P.INK)
