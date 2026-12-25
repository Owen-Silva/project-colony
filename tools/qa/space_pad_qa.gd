extends SceneTree
## SPACE pad in the running game (tools/qa/cloud_space_pad.sh, 1280x720 and 1920x1080): the Research screen's space cards,
## the launch pad and its rocket in a town by day and night, the building panel in each state. The panel is opened by a
## click on the pad and every button is pressed with the mouse; what it says is checked against the sim.
## Prints "PADQA PASS|FAIL ..", "PADQA summary: N pass, M fail", "PADQA GATE OK|BAD". Shots into --out=DIR.

const QA = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const SpaceView = preload("res://game/space_view.gd")

var main
var qa
var out := "shots"
var panel_only := false              # --panel: only the panel in each state (a small window, where the rest has no room)
var fails := 0
var passes := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		panel_only = panel_only or a == "--panel"
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail := "") -> bool:
	passes += int(ok)
	fails += int(not ok)
	print("PADQA %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func _light(s, night: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = (Defs.NIGHT_START + 30 * 40) if night else (Defs.DAY_TICKS * 3 / 10)

func _stand(s, x: int, y: int) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_y = s.hero_y

func _tree(s) -> void:
	var tech = s.colony.tech
	for id in ["rocketry", "space_flight"]:
		tech.done.erase(id)
	await qa.point(Vector2(root.size) - Vector2(4, 4))
	await qa.tap(KEY_R)
	var ts = main.tech_screen
	if not check("R opens Research", await qa.until(func(): return ts.is_open(), 2.0)):
		return
	ts.refresh(s)
	await qa.frames(4)
	if check("a tab for the space cards", ts.stage_tabs.has(8), str(ts.stage_tabs.keys())):
		await qa.click(ts.stage_tabs[8])
	await qa.frames(6)
	for id in ["rocketry", "space_flight"]:
		if check("%s has a card" % id, ts.cards.has(id)):
			var c: Control = ts.cards[id]
			ts.tree_scroll.ensure_control_visible(c)
			await qa.frames(4)
			check("%s's card shows whole" % id, ts.tree_scroll.get_global_rect().grow(1).encloses(c.get_global_rect()), str(c.get_global_rect()))
			for o in ts.cards:
				if o != id and ts.cards[o].is_visible_in_tree() and ts.cards[o].get_global_rect().grow(-1).intersects(c.get_global_rect()):
					check("%s's card is free of %s" % [id, o], false)
			await qa.point(c.get_global_rect().get_center())
			await qa.frames(6)
			await qa.shot("tree-%s" % id)
			await qa.point(Vector2(root.size) - Vector2(4, 4))
	await qa.tap(KEY_R)
	await qa.until(func(): return not ts.is_open(), 1.0)
	for id in ["rocketry", "space_flight"]:
		tech.done[id] = true

## The panel's words against the sim, and its place on the screen.
func _panel(s, b: Dictionary, name: String, why := "") -> void:
	await qa.wait(0.6)
	var p = main.hud_colony.pad_row
	if not check(name + ": the rocket lines show", p.is_visible_in_tree(), "'%s'" % p.info.text):
		return
	var want: String = ["No rocket on the pad.", "%d%% built" % Pad.built_pct(b), "Fuel: %d%%" % Pad.fuel_pct(b), "Ready to load."][Pad.state(b)]
	check(name + ": the state is the sim's", p.info.text.contains(want), "'%s'" % p.info.text)
	check(name + ": the reason is the sim's", p.why.text == (Pad.why(s, b) if why == "" else why), "'%s'" % p.why.text)
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	check(name + ": the panel is on the screen", win.encloses(main.hud_colony.panel.get_global_rect()), str(main.hud_colony.panel.get_global_rect()))
	check(name + ": the rocket lines fit the panel", main.hud_colony.panel.get_global_rect().grow(1).encloses(Rect2(p.global_position, Vector2(p.size.x, 1))))
	if Pad.state(b) == Pad.READY:
		var seen: Rect2 = main.hud_colony._mid_box.get_global_rect().intersection(win).grow(0.5)
		for f: Button in [p.load_btn, p.where_btn, p.launch_btn]:
			check("%s: '%s' shows without scrolling" % [name, f.text], f.is_visible_in_tree() and seen.encloses(f.get_global_rect()), "%s in %s" % [f.get_global_rect(), seen])
	await qa.shot("panel-" + name)

func _press(b: Button) -> void:
	if check("'%s' can be pressed" % b.text, b.is_visible_in_tree() and not b.disabled):
		if not Rect2(Vector2.ZERO, Vector2(root.size)).has_point(b.get_global_rect().get_center()):
			await qa.scroll_into_view(b)
		await qa.click(b)
		await qa.frames(4)

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.tech_screen != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	var s = main.sim
	s.paused = true
	s.difficulty = Defs.Difficulty.PEACEFUL          # the world's own: a save restores the colony's from it
	s.colony.difficulty = Defs.Difficulty.PEACEFUL
	s.colony.tech.levels_switch_on()
	s.colony.tech.unlock_all(true)
	s.colony.tech.done["space_alloys"] = true
	if panel_only:
		s.colony.tech.done["rocketry"] = true
		s.colony.tech.done["space_flight"] = true
	else:
		await _tree(s)
	# a town: pad, power, storage, a street of houses
	var p: Vector2i = Rig._spot(s, 14, 12)
	if not check("room for a town", p.x >= 0):
		_end()
		return
	var b: Dictionary = Rig._add(s, "launch_pad", p.x + 4, p.y + 3)
	Rig._add(s, "warehouse", p.x + 10, p.y + 3)
	Rig._add(s, "power_pole", p.x + 9, p.y + 6)
	for i in 4:
		var g: Dictionary = Rig._add(s, "coal_generator", p.x + 10 + (i % 2) * 2, p.y + 7 + (i / 2) * 2)
		g["fuel"] = 1000000
	for i in 3:
		Rig._add(s, "house", p.x, p.y + 3 + i * 3)
	s.colony.set_workers(int(b.id), 4)
	for w in Rig.WHOLE:
		s.colony.stock[w[0]] = 200
	main.set_hand("")
	_stand(s, p.x + 6, p.y + 10)
	check("the pictures are ready", await qa.until(func(): return SpaceView.ready(), 30.0))
	await qa.wait(1.0)
	# the panel, opened by a click on the pad
	main._set_zoom(1.0)
	_light(s, false)
	await qa.wait(1.0)
	var sp = qa.world_point(Vector2i(int(b.x) + 2, int(b.y) + 2))
	if sp != null:
		await qa.click(sp, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.3)
	if not check("a click on the pad opens its panel", main.selected_id == int(b.id) and main.hud_colony.panel.visible, "selected %d" % main.selected_id):
		main.select_building(int(b.id))
	s.paused = false
	await qa.wait(1.5)                     # the power net and the crew settle
	var row = main.hud_colony.pad_row
	s.paused = true
	await _panel(s, b, "0-empty")
	s.paused = false
	await _press(row.build_btn)
	check("the button started a rocket", await qa.until(func(): return Pad.state(b) == 1, 5.0))
	s.paused = true
	for at in [["1-building", 1, 5], ["2-fuel", 4, 6], ["3-ready", 5, 0]]:
		b["rk"] = {"s": at[1], "n": at[2]}
		await _panel(s, b, at[0])
	# the crew in bed: the game is paused, so each worker's own task is put back after the picture
	b["rk"] = {"s": 1, "n": 5}
	var crew: Array = s.colony.agents.filter(func(a): return int(a.b) == int(b.id))
	check("the pad has a crew", not crew.is_empty(), str(crew.size()))
	var was := crew.map(func(a): return a.task)
	for a in crew:
		a["task"] = {"k": "shelter", "s": "go"}
	await _panel(s, b, "1-asleep", "The crew is asleep. Work goes on in the morning.")
	for i in crew.size():
		crew[i]["task"] = was[i]
	await qa.wait(0.6)
	await _press(row.stop_btn)
	await _panel(s, b, "4-stop-asks")
	check("the first press only asks", b.has("rk"))
	s.paused = false
	await _press(row.yes_btn)
	check("the second press stops it", await qa.until(func(): return not b.has("rk"), 5.0))
	s.paused = true
	if panel_only:
		_end()
		return
	# the map: the building steps, then day and night. The hero stands high, so the whole rocket is on the screen
	_stand(s, p.x + 3, p.y + 2)
	main.select_building(-1)
	main.hud_colony.panel.visible = false
	for look in [["pad", -1, 0], ["rocket-half", 1, 5], ["rocket-fuel", 4, 6], ["rocket-ready", 5, 0]]:
		b.erase("rk")
		if int(look[1]) >= 0:
			b["rk"] = {"s": look[1], "n": look[2]}
		for night in [false, true]:
			_light(s, night)
			main._set_zoom(1.0)
			await qa.wait(1.2)
			await qa.shot("%s-%s" % [look[0], "night" if night else "day"])
	check("the lit windows are on at night", main.colony_view.levels_view.mask.rebuilds > 0)
	main._set_zoom(2.0)
	await qa.wait(1.2)
	await qa.shot("near-night")
	_light(s, true)
	main._set_zoom(0.5)
	await qa.wait(1.2)
	await qa.shot("far-night")
	_light(s, false)
	main._set_zoom(1.0)
	b.erase("rk")
	b.done = false
	for i in 3:
		b.progress = int(Defs.build_of(b)) * 100 * (2 * i + 1) / 6
		await qa.wait(0.6)
		await qa.shot("site-%d" % (i + 1))
	b.done = true
	main.set_hand("launch_pad")
	_stand(s, p.x + 8, p.y + 14)
	await qa.wait(1.0)
	await qa.point(Vector2(root.size) * 0.5 + Vector2(-60, 110))
	await qa.wait(0.6)
	check("the pad shows in the hand", main.colony_view.ghost_kind == "launch_pad", str(main.colony_view.ghost_kind))
	await qa.shot("in-hand")
	_end()

func _end() -> void:
	print("PADQA summary: %d pass, %d fail" % [passes, fails])
	print("PADQA GATE OK" if fails == 0 and passes > 0 else "PADQA GATE BAD")
	quit(0 if fails == 0 else 1)
