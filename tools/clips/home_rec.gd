extends SceneTree
## Landing-page footage of the six home designs (WINDOWED: needs a real renderer; cloud: xvfb).
## Instances res://ui/home/designs/<id>/design.tscn on its own, hides the menu (buttons, logo, title text,
## version label, chips, dials) so only the living background shows, and saves PNG frames.
## Run with --fixed-fps 30 so every frame advances the design by exactly 1/30 s (deterministic).
##   <godot> --path . --resolution 1920x1080 --fixed-fps 30 -s tools/clips/home_rec.gd -- \
##       --out=DIR --design=<id> --mode=sample [--n=8]
##     DIR/sample_<id>_<k>.png at k/n of the design's loop.
##   ... --mode=record --start=<s> --frames=<N> [--speed=<x>]
##     DIR/<id>/f00000.png .. f<N-1>.png from loop time <s>, at <x> times the design's own speed
##     (timelapse: its own `time_scale` knob; others: the loop clock is set each frame). Then quits.
##   --hold=<u>   valley_dawn only: hold its camera where it is at loop phase u while the valley lives on
##                (its camera pans the whole valley over 150 s; a cross-fade over a pan would double the image).

const DESIGNS := "res://ui/home/designs/%s/design.tscn"
## Full loop of each design in seconds (its own constant; landing_day = master loop = landing x clouds).
const LOOPS := {"valley_dawn": 150.0, "night_camp": 96.0, "from_orbit": 240.0, "landing_day": 76.0,
	"storm_ridge": 72.0, "timelapse": 54.0}
## Menu nodes held by each design (members); every one found is hidden every frame.
const HIDE := ["_logo", "_logo_lit", "_glow", "_version_label", "_version", "_kicker_label", "_name_label",
	"_button_row", "_buttons", "buttons", "_splash", "_panel", "_header", "_planet_label", "_sign_rect", "_ui",
	"_column", "_dial", "_stamp", "_chip", "_callout", "_bar"]

var out := "user://clips"
var id := "valley_dawn"
var mode := "sample"
var n_samples := 8
var start := 0.0
var frames := 0
var speed := 1.0
var hold := -1.0
var d: Node

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		var v: String = kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"out": out = v
			"design": id = v
			"mode": mode = v
			"n": n_samples = int(v)
			"start": start = float(v)
			"frames": frames = int(v)
			"speed": speed = float(v)
			"hold": hold = float(v)
	DirAccess.make_dir_recursive_absolute(out)
	d = load(DESIGNS % id).instantiate()
	d.set("planet_name", "Veyra")
	root.add_child(d)
	_run.call_deferred()

func _hide_menu() -> void:
	for m in HIDE:
		var v = d.get(m)
		if v is CanvasItem:
			v.visible = false
		elif v is Array:
			for b in v:
				if b is CanvasItem:
					b.visible = false
	_hide_buttons(d)

func _hide_buttons(n: Node) -> void:
	for c in n.get_children():
		if c is SubViewport:
			continue
		if c is BaseButton:
			c.visible = false
		else:
			_hide_buttons(c)

## Runs after the design's _process (higher priority value): puts valley_dawn's camera back at phase `u`,
## the same integer-art-px math as its _apply().
class CamHold extends Node:
	var d: Node
	var u := 0.0
	func _process(_delta: float) -> void:
		var VW = load("res://ui/home/designs/valley_dawn/valley_world.gd")
		var k := float(d.get("ui_scale"))
		var half: Vector2 = d.size / k / 2.0
		var tl: Vector2 = VW.cam_center(u) - half - Vector2.ONE
		var itl := tl.floor()
		d.get("_vp").canvas_transform = Transform2D(0.0, -itl)
		d.get("_view").position = (-(tl - itl) * k).round()

func _set_time(t: float) -> void:
	if id == "landing_day":
		d.set("_time", t)
	else:
		d.set("_t", t)
	if id == "timelapse":
		d.set("time_scale", speed)

func _frames(k: int) -> void:
	for i in k:
		await process_frame

func _shot(p: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(p)

func _run() -> void:
	await _frames(10)
	var waited := 0
	while id == "from_orbit" and not d.get("map_ready") and waited < 2000:     # globe map built on a worker
		await process_frame
		waited += 1
	await _frames(45)                       # reveal / fade-in animations finish
	_hide_menu()
	var loop: float = LOOPS[id]
	if mode == "sample":
		for k in n_samples:
			var t := loop * k / n_samples
			_set_time(t)
			await _frames(2)
			_hide_menu()
			var p := out.path_join("sample_%s_%d.png" % [id, k])
			await _shot(p)
			print("CLIP sample %s t=%.2f %s" % [id, t, p])
	else:
		var dir := out.path_join(id)
		DirAccess.make_dir_recursive_absolute(dir)
		if hold >= 0.0:
			var h := CamHold.new()
			h.d = d
			h.u = hold
			h.process_priority = 100000
			root.add_child(h)
		var clock := speed != 1.0 and id != "timelapse"
		_set_time(start)
		await _frames(1)
		var step := speed / 30.0
		var t0 := Time.get_ticks_msec()
		for i in frames:
			if clock:                       # this frame shows start + i * speed / 30 (the design adds 1/30 itself)
				_set_time(fposmod(start + i * step - 1.0 / 30.0, loop))
			_hide_menu()
			await _shot(dir.path_join("f%05d.png" % i))
			if i % 150 == 0:
				print("CLIP rec %s frame %d/%d t=%.3f (%d ms)" % [id, i, frames, float(d.get("_time" if id == "landing_day" else "_t")), Time.get_ticks_msec() - t0])
		print("CLIP rec %s done %d frames" % [id, frames])
	quit()
