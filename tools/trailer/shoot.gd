extends SceneTree
## Lane trailer: renders ONE trailer shot out of the real, running game (res://main.tscn: its own sim, art, UI, world).
## A shot is tools/trailer/shots/<name>.gd (extends tools/trailer/shot_base.gd): it lands a world, stages it, moves the
## camera. Nothing of the game is edited or replaced; the view hooks used are the game's own free camera slot
## (main.command) and its F1 clean screen (main.hud_hidden).
## Movie:  godot --path . --rendering-driver opengl3 --fixed-fps 30 --write-movie f.png -s tools/trailer/shoot.gd
##           -- --shot=s1_coast
## Stills: the same without --write-movie, plus --stills=0,60,119 --out=dir (the frames in between are not drawn).
## Any "--key=value" after that reaches the shot as arg("key"). Prints "SHOT_SKIP=<n>" (leading frames to drop),
## "SHOT_FRAMES=<n>", "SHOT <name> ..." notes and a last line "SHOT <name> END frames=<n> script_errors=<n>".

class Errs extends Logger:
	var mu := Mutex.new()
	var count := 0
	func _log_message(_m: String, _e: bool) -> void:
		pass
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			mu.lock()
			count += 1
			if count <= 12:
				print("SHOT error: %s:%d: %s" % [file, line, why if why != "" else code])
			mu.unlock()

var errs := Errs.new()
var args := {}
var shot
var shot_name := ""
var _rolling := false
var _i := 0
var _stills: Array = []
var _out := "trailer_out/stills"

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			args[a.substr(2, a.find("=") - 2)] = a.substr(a.find("=") + 1)
	shot_name = String(args.get("shot", ""))
	_out = String(args.get("out", _out))
	for f in String(args.get("stills", "")).split(",", false):
		_stills.append(int(f))
	seed(77)
	var scr = load("res://tools/trailer/shots/%s.gd" % shot_name)
	if scr == null:
		print("SHOT %s END frames=0 script_errors=1 (no such shot)" % shot_name)
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	shot = scr.new()
	shot.st = self
	shot.args = args
	_run.call_deferred()

func _run() -> void:
	await shot.boot()
	await shot.setup()
	shot.sim.paused = true                            # what was staged waits for the first frame, however long the bake takes
	await shot.settle()
	shot.sim.paused = false
	print("SHOT_SKIP=%d" % Engine.get_process_frames())
	print("SHOT_FRAMES=%d" % shot.frames)
	_rolling = true
	_i = 0
	if not _stills.is_empty():
		_stills_run()

## Movie: one shot frame per engine frame (frame() runs before the game's own _process of that frame).
func _process(_d: float) -> bool:
	if not _rolling or not _stills.is_empty():
		return false
	if _i >= shot.frames:
		_finish()
		return true
	_clock()
	shot.frame(_i)
	_i += 1
	return false

## The game's wall-clock effects run on the film's time from here (tools/trailer/filmclock.c, cloud only).
func _clock() -> void:
	OS.set_environment("FILM_FRAME", str(_i + 1))
	if _i == 0 or _i == 30:
		print("SHOT clock frame %d at %d ms" % [_i, Time.get_ticks_msec()])

func _stills_run() -> void:
	_stills.sort()
	var last: int = _stills[-1]
	RenderingServer.render_loop_enabled = false
	while _i <= last:
		var want: bool = _stills.has(_i)
		if _stills.any(func(s): return s >= _i and s - _i <= 2):
			RenderingServer.render_loop_enabled = true
		_clock()
		shot.frame(_i)
		await process_frame
		if want:
			await RenderingServer.frame_post_draw
			var img: Image = root.get_texture().get_image()
			var p := "%s/%s_%04d.png" % [_out, shot_name, _i]
			img.save_png(p)
			print("SHOT still %s %s" % [p, img.get_size()])
			RenderingServer.render_loop_enabled = false
		_i += 1
	_finish()
	quit(0)

func _finish() -> void:
	_rolling = false
	OS.set_environment("FILM_FRAME", "-1")            # the clock runs on, or the engine never gets through its quit
	print("SHOT %s END frames=%d script_errors=%d" % [shot_name, _i, errs.count])
