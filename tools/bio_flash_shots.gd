extends SceneTree
## Lane bio-flash: the first frames of a gen 2 landing in the REAL game (main.tscn: terrain, objects, HUD, grade),
## shot as drawn. Base vs lane on one runner (tools/cloud_bio_flash.sh copies this file into both trees): base shows
## today's plains look (ground + trees) until the bake swaps; the lane shows the landing cover, then the biomes.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/bio_flash_shots.gd -- --no-title --out=shots
## Optional: --seeds=77,424242 --tag=lane. Per seed: Bake.reset(), start_new_game(seed, gen 2), then shots of world
## frames 1, 10, 30, 60, the swap frame and swap + 0.5 s (and any frame that would be past 60 while still pending is
## skipped). A SceneTree's _process runs before the nodes', so the viewport image read at tool frame F+k is world
## frame k (frame 1 = the landing frame itself). Each shot prints the drawn frame's pending/cover state and the
## share of pixels that are the cover's dark ("dark"). Lines:
##   BIOFLASH SHOT <tag> seed <s> <name> frame <k> pending <0|1> cover <none|up|fading> dark <0..1> mean <r,g,b>
##   BIOFLASH LANDING <tag> seed <s> wait_ms <w> swap_ms <x> bake_ms <b> frames <n> bare_pending_frames <m>
##   BIOFLASH DONE <tag> shots <n> errors <e> bare_pending_frames <total>
## "bare_pending_frames": frames drawn while the bake was pending with NO opaque cover (base: all of them; lane: 0).

const Bake = preload("res://game/art/biome_bake.gd")
const DARK := Color(0.07, 0.08, 0.1)
const WANT := [1, 10, 30, 60]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("BIOFLASH error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "run"
var seeds: Array = [77, 424242]
var _errs := Errs.new()
var _boot := 2.0            # s to let the boot world settle before the first landing
var _k := -1                # world frame of the image read now (-1: no landing in flight)
var _seed := 0
var _pend_prev := false     # the bake was pending after the last drawn frame's main._process
var _cover_prev := "none"
var _swap_t := -1.0         # s since the swap frame was drawn (-1: not yet)
var _bare := 0
var _bare_total := 0
var _shots := 0
var _frames := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(x): return int(x))
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	OS.add_logger(_errs)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _cover_state() -> String:
	var c = main.chunks.get("cover")       # base has no cover field: null
	if c == null or not is_instance_valid(c) or c.is_queued_for_deletion():
		return "none"
	if not c.visible:
		return "hidden"
	return "fading" if c.fading else "up"

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		print("BIOFLASH no image for %s" % name)
		return
	var w := img.get_width()
	var h := img.get_height()
	var n := 0
	var dark := 0
	var sum := Vector3.ZERO
	for y in range(0, h, 8):
		for x in range(0, w, 8):
			var c := img.get_pixel(x, y)
			n += 1
			sum += Vector3(c.r, c.g, c.b)
			if absf(c.r - DARK.r) < 0.03 and absf(c.g - DARK.g) < 0.03 and absf(c.b - DARK.b) < 0.03:
				dark += 1
	var m := sum / maxf(n, 1)
	var file := "%s_s%d_%s.png" % [tag, _seed, name]
	img.save_png(out.path_join(file))
	_shots += 1
	print("BIOFLASH SHOT %s seed %d %s frame %d pending %d cover %s dark %.3f mean %.2f,%.2f,%.2f" % [tag, _seed, name, _k,
			1 if _pend_prev else 0, _cover_prev, float(dark) / maxf(n, 1), m.x, m.y, m.z])

func _process(d: float) -> bool:
	if _boot > 0.0:
		_boot -= d
		return false
	if _k < 0:
		if seeds.is_empty():
			print("BIOFLASH DONE %s shots %d errors %d bare_pending_frames %d" % [tag, _shots, _errs.count, _bare_total])
			quit()
			return true
		_seed = seeds.pop_front()
		Bake.reset()                       # the set is cached from an earlier landing: bake it again
		main.start_new_game(_seed, 0, -1, 2)
		_k = 0
		_frames = 0
		_bare = 0
		_swap_t = -1.0
		_record.call_deferred()            # what world frame 1 is drawn with (after main._process)
		return false
	# The image now is world frame _k + 1 (drawn after the last _process; state recorded then).
	_k += 1
	var pend: bool = _pend_prev
	if pend:
		_frames += 1
		if _cover_prev != "up":
			_bare += 1
	if _k in WANT and (pend or _k == 1):
		_shot("f%02d" % _k)
	if not pend and _swap_t < 0.0:
		_swap_t = 0.0
		_shot("swap")
	elif _swap_t >= 0.0:
		_swap_t += d
		if _swap_t >= 0.5:
			_shot("swap_p05")
			var c = main.chunks
			print("BIOFLASH LANDING %s seed %d wait_ms %.0f swap_ms %.1f bake_ms %.1f frames %d bare_pending_frames %d" % [tag,
					_seed, c.landing_wait_ms, c.landing_swap_ms, c.landing_bake_ms, _frames, _bare])
			_bare_total += _bare
			_k = -1
			_boot = 1.0
			return false
	if _k > 3000:
		print("BIOFLASH landing seed %d never swapped" % _seed)
		_k = -1
		return false
	# The swap and the cover change inside main._process (after this call): a deferred call runs once this frame's
	# nodes have processed, before it is drawn, so it records what the frame is drawn with.
	_record.call_deferred()
	return false

func _record() -> void:
	_pend_prev = main.chunks.bake_pending()
	_cover_prev = _cover_state()
