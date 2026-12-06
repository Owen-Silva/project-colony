extends SceneTree
## Runs ONE lane test file headless (the pure test_* methods only; no scene tests), for quick local checks while the
## full suite (tests/run_tests.gd) is reserved for cloudtest. Same `t` API as the runner: t.check(cond, msg), t.tmp_dir.
##   <console exe> --headless --path . -s tools/run_test_file.gd -- tests/test_econ_l3.gd [--only=substring] [--skip=substring]
## Prints PASS/FAIL per method and "N passed, M failed". Grep the output for "SCRIPT ERROR" too: a runtime error in a
## test aborts that method (the runner counts it as a failure; this tool reports it only through Godot's own log).

var tmp_dir := ""
var _cur := ""
var _failed := false

func _init() -> void:
	var path := ""
	var only := ""
	var skip := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7)
		elif a.begins_with("--skip="):
			skip = a.substr(7)
		elif a.ends_with(".gd"):
			path = a if a.begins_with("res://") else "res://" + a
	tmp_dir = "user://test_tmp/%d/" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var scr = load(path)
	if scr == null or not scr.can_instantiate():
		print("cannot load %s (missing or parse error)" % path)
		print("0 passed, 1 failed")
		quit(1)
		return
	var obj = scr.new()
	if obj == null:
		print("cannot instantiate %s" % path)
		print("0 passed, 1 failed")
		quit(1)
		return
	var passed := 0
	var failed := 0
	for m in obj.get_script().get_script_method_list():
		var mname: String = m.name
		if not mname.begins_with("test_") or (only != "" and not mname.contains(only)) or (skip != "" and mname.contains(skip)):
			continue
		_cur = mname
		_failed = false
		var t0 := Time.get_ticks_msec()
		obj.call(mname, self)
		var dt := Time.get_ticks_msec() - t0
		if _failed:
			failed += 1
			print("FAIL %s:%s (%d ms)" % [path.get_file(), mname, dt])
		else:
			passed += 1
			print("PASS %s:%s (%d ms)" % [path.get_file(), mname, dt])
	print("%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)

func check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("  [%s] %s" % [_cur, msg])
		_failed = true
