extends SceneTree
## Lane orbit-join: the window of the real game is closed while the orbit screen is open. Does the game end cleanly?
##   Godot --path . -s tools/qa/orbit_close.gd --no-title -- --case=none|quiet|fight|flight
## none = the orbit screen was never opened, quiet = open with ships and nothing going on, fight = open while they shoot,
## flight = opened, left again for the flight screen, shut = opened and closed again, still = open, but its clock stands,
## nosky = open, its sky hidden, body = the ships are there but no screen was opened, map = only the space map was opened,
## wait = open for 25 s, settle = open, and every planet a worker still paints is waited for first. The exit code is the answer: tools/qa/cloud_orbit_close.sh.

const QA = preload("res://tools/qa/qa_lib.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Art = preload("res://ui/space_map_art.gd")

var qa
var main
var case := "none"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			case = a.substr(7)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, "shots")
	qa.main = main
	_run.call_deferred()

func _over(uni, pid: int, kind: int, to: int) -> Dictionary:
	var r: Dictionary = uni.fleet.ship(uni.fleet.add(pid, kind, uni.HOME, uni.tick))
	r.to = to
	r["pad"] = 0
	r.ph = Ships.Ph.ORBIT
	return r

func _run() -> void:
	if not await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0):
		print("CLOSE %s: the game did not start" % case)
		quit(9)
		return
	await qa.wait(2.0)
	var uni = main.uni
	var ui = main.space_ui
	if Rig.town(main.sim).is_empty():
		print("CLOSE %s: no town" % case)
		quit(9)
		return
	main.set_hand("")
	if case == "map":
		ui.open_map()
		await qa.wait(3.0)
	elif case != "none":
		main.sim.add_player("Kai", "", 1)
		var to: int = uni.target()
		uni.open_body(to)
		var mine := _over(uni, 0, Ships.Kind.FIGHTER, to)
		_over(uni, 0, Ships.Kind.TRANSPORT, to)
		var foe := _over(uni, 1, Ships.Kind.FIGHTER, to)
		if case == "fight":
			mine["task"] = Orbit.Task.ATTACK
			mine["foe"] = 1
			foe["task"] = Orbit.Task.ATTACK
			foe["foe"] = 0
		if case != "body":
			ui.open_orbit(to)
		await qa.wait(3.0)
		if case != "body":
			print("CLOSE %s: the orbit screen is %s" % [case, "open" if ui.orbit.is_open() else "NOT OPEN"])
		match case:
			"shut":
				ui.orbit.close()
				await qa.wait(1.0)
			"still":
				ui.orbit.set_process(false)
				await qa.wait(1.0)
			"nosky":
				ui.orbit.sky.visible = false
				await qa.wait(1.0)
			"wait":
				await qa.wait(22.0)
			"settle":
				for w in Art._works.values():
					WorkerThreadPool.wait_for_task_completion(w.task)
				Art._works.clear()
		if case == "flight":
			ui.orbit.close()
			ui.open_map()
			await qa.wait(1.0)
	print("CLOSE %s: closing the window; %d planets in a worker's hands (%s), %d frames drawn" % [case, Art._works.size(),
		", ".join(Art._works.values().map(func(w): return "done" if WorkerThreadPool.is_task_completed(w.task) else "at work")), Engine.get_frames_drawn()])
	root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)     # what Godot does when the X is pressed
	root.close_requested.emit()
	await qa.wait(5.0)
	print("CLOSE %s: STILL RUNNING" % case)
	quit(8)
