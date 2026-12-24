extends "res://tools/qa/nits_3_shots.gd"
## Lane births C: the overview with the Families card's "couples have no room" line and the Beds line, in the real game at
## one window size: as the town is, then with a big town's numbers written in (the widest words). Judged as nits_3_shots
## does. Run: tools/qa/cloud_births_shots.sh

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	while main.sim.tick < TICKS:
		main.sim.step()
	main.sim.paused = true
	main.cit_ui.sync()
	await qa.wait(1.0)
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	main.overview.open(main.sim)
	await qa.wait(1.5)
	var card = main.overview.find_child("FamiliesPanel", true, false)
	var stop: Label = card.find_child("NoChild", true, false) if card != null else null
	var beds: Label = main.overview.values["Beds"]
	if stop == null:
		_fault("overview", "no line for the couples")
	else:
		print("N3 WORDS real: '%s' | '%s' | stops %s" % [beds.text, stop.text, main.sim.families.couples_stopped(main.sim.colony)])
		await _shot("overview_real", main.overview.panel)
		await _to(stop)
		stop.text = "128 couples live in a full home. A bigger home makes room for a child."
		stop.visible = true
		await qa.wait(0.6)
		print("N3 WORDS full home: '%s' (%d lines)" % [stop.text, stop.get_line_count()])
		await _shot("overview_full_home", main.overview.panel)
		stop.text = "128 couples have no room for a child. Build houses."
		main.overview._new_beds = 113
		await qa.wait(0.6)
		print("N3 WORDS big: '%s' (%d lines) | '%s' (%d lines)" % [beds.text, beds.get_line_count(), stop.text, stop.get_line_count()])
		await _shot("overview_card", main.overview.panel)
		await _to(beds)
		await _shot("overview_beds", main.overview.panel)
	print("N3 DONE %dx%d shots=%d faults=%d" % [size.x, size.y, qa.shots.size(), faults])
	quit()

## On a small window the page scrolls: bring the line into view.
func _to(c: Control) -> void:
	var n := c.get_parent()
	while n != null:
		if n is ScrollContainer:
			(n as ScrollContainer).ensure_control_visible(c)
		n = n.get_parent()
	await qa.wait(0.3)
