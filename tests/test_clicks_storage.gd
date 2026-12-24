extends RefCounted
## Lane v030-clicks item 1: a click on a storage opens its goods, so the goods screen has a button to the building's own
## panel (level, upgrade, workers). Red before: storage_screen.gd had no building_btn and main.gd did not listen to it.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Levels = preload("res://sim/levels.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const VP := Vector2i(1280, 720)

func _main(t, tag: String):
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	return Rig.main_at(t, tag, VP, s)

func scene_test_clicks_storage_to_its_panel(t) -> void:
	var m = _main(t, "storage")
	var id := Rig.built(t, m, "storage")
	if id > 0:
		var b = m.my_colony().building(id)
		Rig.click_tile(m, Vector2i(b.x, b.y), MOUSE_BUTTON_RIGHT)
		Rig.settle(m)
		t.check(m.storage_screen.is_open(), "a right click on a storage opens its goods")
		var btn: Button = m.storage_screen.building_btn
		t.check(btn.text == "Upgrade...", "a storage with a next level says Upgrade... (%s)" % btn.text)
		if Rig.press(t, m, btn, "Upgrade..."):
			t.check(not m.storage_screen.is_open(), "the goods screen closed")
			t.check(m.selected_id == id and m.hud_colony.panel.visible, "the building's own panel is open (%d)" % m.selected_id)
	Rig.done(m)

func scene_test_clicks_storage_at_the_top_level(t) -> void:
	var m = _main(t, "storagetop")
	var id := Rig.built(t, m, "storage")
	if id > 0:
		m.my_colony().building(id).lv = Levels.max_level("storage")
		m.open_storage(id)
		Rig.settle(m)
		var btn: Button = m.storage_screen.building_btn
		t.check(btn.text == "Building", "no next level: it says Building (%s)" % btn.text)
		if Rig.press(t, m, btn, "Building"):
			t.check(m.selected_id == id, "it still leads to the panel")
	Rig.done(m)

## The starting crate has no levels: no button on it.
func scene_test_clicks_crate_has_no_building_button(t) -> void:
	var m = _main(t, "crate")
	m.open_storage(int(m.my_colony().buildings[0].id))
	Rig.settle(m)
	t.check(m.storage_screen.is_open() and not m.storage_screen.building_btn.visible, "the crate shows no Building button")
	Rig.done(m)
