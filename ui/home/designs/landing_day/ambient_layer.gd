extends Node2D
## Ambient life over the clearing: butterflies on closed loops (whole cycles per landing loop) and
## slow cloud shadows drifting across (one pass per CLOUD_LOOPS landing loops, wrapping off-screen).

const TL = preload("res://ui/home/designs/landing_day/timeline.gd")
const D = preload("res://ui/home/designs/landing_day/draw_util.gd")

const CLOUD_LOOPS := 4
# [colour, centre as fraction of the canvas, radii px, x / y cycles per loop, phase]
const FLIES := [
	[0, Vector2(0.17, 0.58), Vector2(26, 14), Vector2(2, 3), 0.0],
	[1, Vector2(0.62, 0.40), Vector2(30, 12), Vector2(3, 4), 1.7],
	[2, Vector2(0.24, 0.86), Vector2(22, 10), Vector2(2, 5), 3.1],
]

var art                      # the game's ArtSet (butterflies)
var mine                     # LanderArt (cloud shadows)
var canvas := Vector2(640, 360)
var master := 0.0            # 0 .. LOOP * CLOUD_LOOPS

func show_at(master_t: float) -> void:
	master = master_t
	queue_redraw()

func _draw() -> void:
	if art == null or mine == null:
		return
	var cyc := fposmod(master, TL.LOOP)
	var w := TAU / TL.LOOP
	for f in FLIES:
		var c: Vector2 = canvas * f[1]
		var r: Vector2 = f[2]
		var k: Vector2 = f[3]
		var ph: float = f[4]
		var p := c + Vector2(sin(cyc * w * k.x + ph) * r.x, sin(cyc * w * k.y + ph * 1.3) * r.y)
		var bob := sin(cyc * w * 19.0 + ph) * 2.0
		var fr := int(cyc * 12.0 + ph * 3.0) % 4
		var face := 1 if cos(cyc * w * k.x + ph) >= 0.0 else -1
		D.spr(self, art, "fx/butterfly%d#%d" % [f[0], fr], p + Vector2(0, bob), face)
	var span := canvas.x + 360.0
	var u := master / (TL.LOOP * CLOUD_LOOPS)
	for n in 3:
		var x := fposmod(n * span / 3.0 + u * span, span) - 180.0
		var y := canvas.y * (0.22 + 0.3 * n)
		D.spr(self, mine, "cloud/%d" % n, Vector2(x, y))
