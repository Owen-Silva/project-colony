extends SceneTree
## Lane helper: screenshots of the "?" helper panel in a running world, against the test file's fake endpoint
## (never the real host). Shots: the controls card (F4 line), a short conversation (an answer + a strategy
## refusal), then the daily limit with Request more, then the switched-off "paused for now" line. Usage (window
## size via --resolution):
##   godot --path . --resolution 1280x720 -s tools/helper_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Prints "HELPER SHOT <png> <size>" per shot and "HELPER SHOTS errors: N" at the end.

const FakeServer = preload("res://tests/test_helper.gd").FakeServer

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("HELPER SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var srv
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _errs := Errs.new()
var _reset := 0

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	srv = FakeServer.new()
	srv.start()
	_reset = int(Time.get_unix_time_from_system()) + 5 * 3600 + 17 * 60
	srv.replies["/v1/status"] = [200, JSON.stringify({"ok": true, "remaining": 143, "limit": 150, "resets_at": _reset, "request_pending": false, "paused": false})]

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("helper_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("HELPER SHOT %s %s" % [p, img.get_size()])

func _idle(p) -> bool:
	return not p.client.busy() and p._queue.is_empty()

func _process(d: float) -> bool:
	_t += d
	srv.step()
	var p = main.helper
	match _step:
		0:
			if _t > 4.0:
				main.hud_survival.show_help()   # the controls card (new worlds show it): the F4 line must fit
				_t = 0.0
				_step = 10
		10:
			if _t > 0.6:
				_shot("card")
				p.client.base_url = srv.url()
				p.client.id_path = "user://helper_shots_id.cfg"
				p.open()
				_step = 1
		1:
			if _idle(p):
				srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "answer", "remaining": 142, "limit": 150, "resets_at": _reset,
					"answer": "A sawmill takes 1 log and makes 2 planks. Each worker needs 6 seconds per log at 1x speed, and it holds up to 12 planks before its workers stop. It needs a free worker to run."})]
				p.ask("How does the sawmill work?")
				_step = 2
		2:
			if _idle(p):
				srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "strategy", "remaining": 141, "limit": 150, "resets_at": _reset,
					"answer": "I only explain how the game works, so I can't pick that for you. Ask me how something works and I'll explain it."})]
				p.ask("Where should I put my army?")
				_step = 3
		3:
			if _idle(p):
				_t = 0.0
				_step = 4
		4:
			if _t > 0.6:
				_shot("answer")
				srv.replies["/v1/ask"] = [429, JSON.stringify({"ok": false, "error": "limit", "remaining": 0, "limit": 150, "resets_at": _reset, "request_pending": false})]
				p.ask("What does a mill do?")
				_step = 5
		5:
			if _idle(p):
				_t = 0.0
				_step = 6
		6:
			if _t > 0.6:
				_shot("limit")
				srv.replies["/v1/ask"] = [503, JSON.stringify({"ok": false, "error": "unavailable"})]
				p.ask("Are you there?")
				_step = 7
		7:
			if _idle(p):
				_t = 0.0
				_step = 8
		8:
			if _t > 0.6:
				_shot("paused")
				srv.stop()
				print("HELPER SHOTS errors: %d" % _errs.count)
				return true
	if _t > 40.0:
		print("HELPER SHOTS stuck at step %d" % _step)
		print("HELPER SHOTS errors: %d" % (_errs.count + 1))
		return true
	return false
