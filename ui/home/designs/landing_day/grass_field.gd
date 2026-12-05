extends Node2D
## The grass round the landing point: a few hundred blades that sway gently and are pressed flat
## and outward by the jets (lean -3..3 picks a pre-drawn blade). Shared by both crossfaded states:
## the push is the two states' thrust blended by the crossfade weight, so it never pops.

const TL = preload("res://ui/home/designs/landing_day/timeline.gd")
const D = preload("res://ui/home/designs/landing_day/draw_util.gd")

const COUNT := 260
const RX := 132.0
const RY := 58.0

var mine
var pad := Vector2(256, 236)
var cycle := 0.0
var _blades: Array = []        # [offset from pad, height, variant, phase]

func setup(art_set, pad_point: Vector2) -> void:
	mine = art_set
	pad = pad_point
	if _blades.is_empty():
		for i in COUNT:
			# Denser near the middle (where the wash is), deterministic.
			var a := D.rnd(i, 31) * TAU
			var r := pow(D.rnd(i, 32), 0.6)
			var off := Vector2(cos(a) * RX * r, sin(a) * RY * r)
			_blades.append([off.round(), [4, 5, 6][i % 3], int(D.rnd(i, 33) < 0.5), D.rnd(i, 34) * TAU])
		_blades.sort_custom(func(a, b): return a[0].y < b[0].y)
	queue_redraw()

func show_at(cycle_t: float) -> void:
	cycle = cycle_t
	queue_redraw()

## Push 0..1 felt at offset `off` from the pad, plus its source x (blades lean away from it).
func _push(off: Vector2) -> Vector2:
	var w := TL.fade_w(cycle)
	var best := 0.0
	var src_x := 0.0
	for st in [[cycle, 1.0 - w], [cycle - TL.LOOP, w]]:
		var tt: float = st[0]
		var wt: float = st[1]
		if wt <= 0.001:
			continue
		var s := TL.craft_ground(tt)
		var d := ((off - s) / Vector2(RX * 0.95, RY * 0.95)).length()
		var fall := clampf(1.25 - d, 0.0, 1.0)
		var live := TL.ground_thrust(tt) * fall
		var rest := TL.flattened(tt) * clampf(1.0 - d * 1.3, 0.0, 1.0)
		var v := maxf(live, rest) * wt
		if v > best:
			best = v
			src_x = s.x
	return Vector2(best, src_x)

func _draw() -> void:
	if mine == null:
		return
	var live := TL.ground_thrust(cycle) * (1.0 - TL.fade_w(cycle))
	var breeze := TAU / TL.LOOP
	for b in _blades:
		var off: Vector2 = b[0]
		var ph: float = b[3]
		var push := _push(off)
		var dir := 1.0 if off.x >= push.y else -1.0
		var flutter := sin(cycle * 41.0 + ph) * 0.7 * live
		var sway := sin(cycle * breeze * 6.0 + off.x * 0.05 + ph * 0.3) * 0.9 * (1.0 - push.x)
		var lean := clampi(int(round(push.x * 3.4 * dir + flutter * dir + sway)), -3, 3)
		D.spr(self, mine, "blade/%d/%d/%d" % [b[1], lean, b[2]], pad + off)
