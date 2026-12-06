extends SceneTree
## Runs only tests/test_stage3_pacing.gd (the full suite takes minutes; this is the pacing lane's driver).
## godot --headless --path . -s tools/s3pace_run.gd   (COLONY_S3PACE=1 for the full run; see tools/cloud_s3pacing.sh)

var passed := 0
var failed := 0
var _bad := false

func check(cond: bool, msg: String) -> void:
	if not cond:
		_bad = true
		print("  [FAIL] " + msg)

func _init() -> void:
	var obj = load("res://tests/test_stage3_pacing.gd").new()
	for m in obj.get_script().get_script_method_list():
		var name: String = m.name
		if not name.begins_with("test_"):
			continue
		_bad = false
		var t0 := Time.get_ticks_msec()
		obj.call(name, self)
		if _bad:
			failed += 1
		else:
			passed += 1
		print(("FAIL " if _bad else "PASS ") + "test_stage3_pacing.gd:" + name + "  (%d ms)" % (Time.get_ticks_msec() - t0))
	print("%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
