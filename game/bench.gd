extends Node
## --bench[=seconds]: walks a fixed route (through the command queue, like a player), starting
## 40 tiles west of the seam so it crosses x = W-1 -> 0, zooms out mid-way, then prints one
## BENCH line and quits. --shot also saves a screenshot just after the seam crossing and one
## zoomed out (the saves cause a frame hitch, so don't use --shot for the numbers).

const Defs = preload("res://sim/defs.gd")

var main
var seconds := 40.0
var shot := false
var _t := 0.0
var _deltas := PackedFloat32Array()
var _shot_done := false
var _zoom_shot_done := false
var _start_laps := 0
var _crossed := false

const WARMUP := 2.0

## (fraction of the run, move dir, zoom)
const ROUTE := [
	[0.00, Vector2i(0, 0), 3],
	[0.05, Vector2i(1, 0), 3],      # east across the seam
	[0.30, Vector2i(1, -1), 3],
	[0.45, Vector2i(1, 0), 1],      # zoomed all the way out: most chunks on screen
	[0.65, Vector2i(0, 1), 1],
	[0.80, Vector2i(-1, 1), 2],
	[1.00, Vector2i(0, 0), 2],
]

func _ready() -> void:
	_start_laps = main.laps
	print("BENCH start: %.0f s, renderer %s" % [seconds, main.renderer_name()])

func _process(delta: float) -> void:
	_t += delta
	if _t > WARMUP:
		_deltas.append(delta)
	var f := _t / seconds
	for step in ROUTE:
		if f >= step[0]:
			main.move_override = step[1]
			if main.zoom != step[2]:
				main._set_zoom(step[2])
	if main.laps != _start_laps:
		_crossed = true
	if shot and _crossed and not _shot_done and main.render_px.x > Defs.WORLD_W * Defs.TILE_PX + 48:
		_shot_done = true
		var p := "user://bench_seam.png"
		get_viewport().get_texture().get_image().save_png(p)
		print("BENCH screenshot: " + ProjectSettings.globalize_path(p))
	if shot and not _zoom_shot_done and f >= 0.55:
		_zoom_shot_done = true
		var p2 := "user://bench_zoom1.png"
		get_viewport().get_texture().get_image().save_png(p2)
		print("BENCH screenshot: " + ProjectSettings.globalize_path(p2))
	if _t >= seconds:
		_finish()

func _finish() -> void:
	set_process(false)
	var n := _deltas.size()
	var total := 0.0
	for d in _deltas:
		total += d
	var sorted := _deltas.duplicate()
	sorted.sort()
	var k := maxi(1, n / 100)
	var worst_sum := 0.0
	for i in range(n - k, n):
		worst_sum += sorted[i]
	var t: Vector2i = main.sim.hero_tile()
	print("BENCH result: renderer=%s avg_fps=%.1f low1_fps=%.1f worst_frame_ms=%.2f worst_chunk_gen_ms=%.2f worst_chunk_build_ms=%.2f chunks_built=%d frames=%d seam_crossed=%s hero_tile=%d,%d" % [
		main.renderer_name(), n / total, k / worst_sum, sorted[n - 1] * 1000.0,
		main.chunks.worst_gen_ms, main.chunks.worst_build_ms, main.chunks.built_total, n,
		str(_crossed), t.x, t.y])
	get_tree().quit()
