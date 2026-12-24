extends SceneTree
## Lane join-wait: the Diplomacy desk opened under the multiplayer line and after the line has gone, and the yes / no
## question, in the real game at one window size. Uses no name that is new in the lane, so the same file runs on the
## base commit: the "before" pictures. The line is the session's own label, with words set here (no invite code).
## Prints "JW ..." facts and ends with "JW DONE <WxH> shots=N". Run: tools/qa/cloud_join_wait_red.sh

const Session = preload("res://net/session.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func _line(sess, words: String) -> void:
	sess._label.text = words
	main.hud._place_session_line()

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(4.0)
	main.sim.paused = true
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	var sess = Session.new()
	root.add_child(sess)
	sess.set_process(false)
	main.hud._sess = sess
	_line(sess, "Waiting for Bob...")
	await qa.wait(0.5)
	main.open_diplomacy()
	await qa.wait(1.0)
	var desk = main.civ_desk
	var a: Rect2 = desk.close_btn.get_global_rect()
	await qa.shot("desk_1_line_%d" % size.x)
	_line(sess, "")
	await qa.wait(1.0)
	var b: Rect2 = desk.close_btn.get_global_rect()
	await qa.shot("desk_2_line_gone_%d" % size.x)
	print("JW DESK %dx%d the Close button: %s with the line, %s after it, moved %s" % [size.x, size.y, a, b, b.position - a.position])
	desk.close()
	main.hud._sess = null
	sess.queue_free()
	var c = load("res://ui/mp_confirm.gd").new()
	root.add_child(c)
	c.ask("2 players are in this world.", "Quitting saves and closes it for everyone.", "Save & Quit", "Cancel", Callable(), Callable())
	await qa.wait(1.0)
	await qa.shot("question_%d" % size.x)
	print("JW QUESTION %dx%d the buttons: %s and %s" % [size.x, size.y, c.yes_btn.get_global_rect(), c.no_btn.get_global_rect()])
	print("JW DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()
