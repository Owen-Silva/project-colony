extends SceneTree
## Build, Command and building info fold the goal strip. A public sawmill has all four automation rules.
## Cloud: bash tools/qa/cloud_simp_cd.sh. Only the sawmill and research are staged directly.

const Qa = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")

var main
var qa: Qa
var col: Control
var wait_btn: Button
var sawmill := 0
var passed := 0
var failed := 0

func _initialize() -> void:
	var out := "shots"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	qa = Qa.new(self, out)
	load("res://sim/sim.gd").citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa.main = main
	_run.call_deferred()

func _run() -> void:
	await qa.wait(3.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	var alerts = main.get_node_or_null("Alerts")
	if alerts != null and alerts.goal_ui == null:
		alerts.poll()
	col = main.get_node_or_null("GoalCards/GoalRoot/GoalColumn")
	wait_btn = main.get_node_or_null("GoalCards/GoalRoot/GoalsWaiting")
	if col == null or wait_btn == null:
		await _shot("01_strip")
		_check("01_strip", false, "missing goal column or Goals button")
		_finish()
		return

	# Qa.tap sends InputEventKey down and up through Input.parse_input_event.
	await _goals("01_strip")
	await qa.tap(KEY_1)
	await _goals("02_build", "build", true)
	await qa.tap(KEY_ESCAPE)
	await _goals("03_build_closed")
	await qa.tap(KEY_2)
	await _goals("04_command", "command", true)
	await qa.tap(KEY_ESCAPE)
	await _goals("05_command_closed")

	await qa.tap(KEY_1)
	await _goals("06_build_again", "build", true)
	if wait_btn.is_visible_in_tree():
		await qa.click(wait_btn)
	await _goals("07_goals_pressed", "build")
	await qa.tap(KEY_2)
	await _goals("08_switch_command", "command", true)
	await qa.tap(KEY_ESCAPE)
	await _goals("09_tools_closed")

	var point = _place_sawmill()
	if point == null:
		await _shot("10_building")
		_check("10_building", false, "no public sawmill site in reach")
		_finish()
		return
	await qa.frames(2)
	await qa.click(point, MOUSE_BUTTON_RIGHT)
	await _goals("10_building", "building", true)
	_automation("10_locked", "Work orders and Logistics", [])
	main.sim.colony.tech.unlock("work_orders")
	await _shot("11_partial")
	_automation("11_partial", "Logistics", ["target", "prio"])
	main.sim.colony.tech.unlock("logistics")
	await _shot("12_unlocked")
	_automation("12_unlocked", "", ["target", "restock", "prio", "auto_assign"])
	await qa.tap(KEY_ESCAPE)
	await _goals("13_building_closed")
	_finish()

## Pick a free tile within the hero's right-click reach, clear of the HUD.
func _place_sawmill():
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for dx in [3, 4, 5, 2, -3, -4, -5]:
		for dy in range(-3, 4):
			var tile := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			var point = qa.world_point(tile)
			if point == null:
				continue
			sawmill = s.colony.place_for("sawmill", tile.x, tile.y, 0)
			if sawmill > 0:
				s.colony.debug_complete(sawmill)
				return point
	return null

func _goals(tag: String, view := "", collapsed := false) -> void:
	await _shot(tag)
	var build: bool = main.build_mode.is_active()
	var command: bool = main.command.is_active()
	var panel: bool = main.hud_colony.panel.is_visible_in_tree()
	var card := col.find_child("Card_*", false, false) as Control
	var strip := col.is_visible_in_tree() and card != null and card.is_visible_in_tree()
	var button := wait_btn.is_visible_in_tree() and (wait_btn.text == "Goals" or wait_btn.text.begins_with("Next: "))
	var ok: bool = not main._modal() and build == (view == "build") and command == (view == "command") \
		and panel == (view == "building") and (not panel or main.selected_id == sawmill)
	if collapsed:
		ok = ok and not col.is_visible_in_tree() and button
	else:
		ok = ok and strip and not wait_btn.is_visible_in_tree()
	_check(tag, ok, "build=%s command=%s panel=%s modal=%s strip=%s Goals=%s" % [
		build, command, panel, main._modal(), strip, button])

func _automation(tag: String, missing: String, expected: Array) -> void:
	var auto = main.hud_colony.auto
	if auto == null or not auto.is_visible_in_tree() or auto.building_id != sawmill:
		_check(tag, false, "sawmill automation panel is not visible")
		return
	var tech = main.sim.colony.tech
	var ok: bool = tech.unlocked("work_orders") == expected.has("target") \
		and tech.unlocked("logistics") == expected.has("restock")
	var visible_rows := []
	for rule in ["target", "restock", "prio", "auto_assign"]:
		var row := auto.get_node_or_null("Row_" + rule) as Control
		if row == null:
			_check(tag, false, "missing row " + rule)
			return
		if row.is_visible_in_tree():
			visible_rows.append(rule)
	var notes := []
	for node in auto.get_children():
		if node is Label and node != auto.head and node.is_visible_in_tree():
			notes.append(node.text)
	var summary := auto.get_node_or_null("LockSummary") as Label
	var grey := summary != null and summary.get_theme_color(&"font_color") == EconUi.MUTED
	if missing.is_empty():
		ok = ok and notes.is_empty() and summary != null and not summary.is_visible_in_tree()
	else:
		ok = ok and grey and summary.is_visible_in_tree() and summary.get_line_count() == 1 \
			and notes == ["Locked: research %s for more rules" % missing]
	_check(tag, ok and visible_rows == expected, "rows=%s notes=%s muted=%s research=%s" % [
		visible_rows, notes, grey, tech.done.keys()])

## Let both HUD polls run, then read the rendered frame.
func _shot(tag: String) -> void:
	await create_timer(0.65).timeout
	await qa.frames(2)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var path := qa.out.path_join("simpcd_%s.png" % tag)
	if img == null or img.is_empty() or img.save_png(path) != OK:
		_check(tag + "_png", false, "could not save " + path)

func _check(tag: String, ok: bool, why: String) -> void:
	if ok:
		passed += 1
		print("SIMPCD PASS " + tag)
	else:
		failed += 1
		print("SIMPCD FAIL %s: %s" % [tag, why])

func _finish() -> void:
	print("SIMPCD SUMMARY pass=%d fail=%d" % [passed, failed])
	if failed == 0:
		print("SIMPCD GATE OK")
	quit(0 if failed == 0 else 1)
