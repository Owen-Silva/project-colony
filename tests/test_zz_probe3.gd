extends RefCounted
## Probe (goes again before the lane is done): what makes the clock card one line taller in the first calm.
const Skies = preload("res://tests/sky.gd")
const UL = preload("res://tests/test_ui_left.gd")

func scene_test_probe_card(t) -> void:
	Skies.under(true, func(_l): _card(t))

func _card(t) -> void:
	var u = UL.new()
	var m = u._main_at(t, Vector2i(1280, 720))
	_say(m, "made")
	u._settle(m)
	_say(m, "settled")
	m.build_mode.enter()
	var panel = m.build_mode.dock
	for on in [false, false, true, false, true, false]:
		u._storm_at(m, on)
		_say(m, "sky %s" % on)
		m._process(0.3)
		_say(m, " one frame")
		u._settle(m, [panel])
		m.build_mode.camera_px(Vector2.ZERO, 1.0)
		u._sort(panel)
		_say(m, " settled, dock at %s" % panel.position.y)
	m.get_parent().queue_free()

func _say(m, what: String) -> void:
	var h = m.hud_survival
	print("PROBE3 %s: card %s min %s chip %s '%s' state %s | weather %s '%s' | shelter %s '%s' | clock '%s' coords %s planet %s | hero %s home %s tick %d paused %s" % [what,
		h._card.size, h._card.get_combined_minimum_size(), h.weather_chip.visible, h.weather_chip.label.text, h.weather_chip.state,
		h.weather_label.visible, h.weather_label.text, h.shelter_label.visible, h.shelter_label.text, h.clock_label.text,
		h.coords_label.visible, h.planet_label.visible, m.sim.hero_tile(), m.sim.colony.home, m.sim.tick, m.sim.paused])
