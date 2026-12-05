extends Node2D
## Valley Dawn: gulls crossing the valley high up (screen space, inside the world viewport, under the
## grade so they take the morning tint), each with its ground shadow far below. Flocks are scheduled on
## the loop phase and are off screen at the loop point, so the loop has no seam.

const VArt = preload("res://ui/home/designs/valley_dawn/valley_art.gd")

## [start u, duration u, from (view fraction), to (view fraction), birds]
const FLOCKS := [
	[0.06, 0.085, Vector2(-0.08, 0.62), Vector2(1.08, 0.18), 3],
	[0.36, 0.10, Vector2(1.08, 0.30), Vector2(-0.08, 0.72), 5],
	[0.70, 0.075, Vector2(0.15, 1.1), Vector2(0.95, -0.1), 2],
]
const LOOP_SECONDS := 150.0
const SHADOW_OFF := Vector2(22, 40)

var u := 0.0
var view := Vector2(640, 360)
var _birds: Array = []
var _shadows: Array = []

func _ready() -> void:
	var a := VArt.get_art()
	_birds = a["birds"]
	_shadows = a["bird_shadows"]

## Bird positions + frames at phase `p` (view px); public so tests can check the loop point.
func birds_at(p: float) -> Array:
	var out: Array = []
	for f in FLOCKS:
		var k: float = (p - float(f[0])) / float(f[1])
		if k < 0.0 or k > 1.0:
			continue
		var from: Vector2 = f[2] * view
		var to: Vector2 = f[3] * view
		var dir := (to - from).normalized()
		var side := Vector2(-dir.y, dir.x)
		var head := from.lerp(to, k)
		for i in int(f[4]):
			var rank := (i + 1) / 2
			var sgn := -1.0 if i % 2 == 1 else 1.0
			var off := -dir * 14.0 * rank + side * 11.0 * rank * sgn
			var bob := Vector2(0, sin((p * LOOP_SECONDS + i * 0.7) * 2.3) * 2.0)
			var ts := p * LOOP_SECONDS + i * 0.37
			var fr := 1
			if fmod(ts, 3.2) < 1.9:                 # flap in bursts, then glide
				fr = [0, 1, 2, 1][int(ts * 9.0) % 4]
			out.append([head + off + bob, fr, dir.x < 0.0])
	return out

func _process(_d: float) -> void:
	queue_redraw()

func _draw() -> void:
	if _birds.is_empty():
		return
	var bs := birds_at(u)
	for b in bs:
		var t: Texture2D = _shadows[b[1]]
		draw_texture(t, ((b[0] as Vector2) + SHADOW_OFF - t.get_size() / 2.0).round())
	for b in bs:
		var t: Texture2D = _birds[b[1]]
		draw_texture(t, ((b[0] as Vector2) - t.get_size() / 2.0).round())
