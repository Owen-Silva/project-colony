extends RefCounted
## Lane v030-clicks item 9: in Command mode (V) a click on a building opens its panel and a hold takes it down, as in
## Build mode. Red before: the left press in game/command_mode.gd handle_input only started a pan (_start_pan), so the
## panel never came and the hold never began.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const Command = preload("res://game/command_mode.gd")

const VP := Vector2i(1280, 720)
const FRAME := 0.05

func _main(t, tag: String) -> Array:
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	var m = Rig.main_at(t, tag, VP, s)
	var id: int = Rig.built(t, m, "shelter")
	Rig.settle(m)
	Rig.key(m, KEY_V)
	Rig.frames(m, 40)
	Rig.settle(m)
	t.check(m.command.active, "key V opens Command mode")
	return [m, id]

## A tile of the shelter on the screen with nobody in front of it (a colonist there takes the click).
func _at(m, id: int) -> Vector2:
	var b = m.my_colony().building(id)
	var sz: Vector2i = Defs.bdef(String(b.kind)).size
	for y in sz.y:
		for x in sz.x:
			var at: Vector2 = m.tile_to_screen(Vector2i(posmod(b.x + x, Defs.WORLD_W), b.y + y))
			if m.selection.colonist_at(at) == 0:
				return at
	return m.tile_to_screen(Vector2i(b.x, b.y))

func scene_test_clicks_command_mode_click_opens(t) -> void:
	var w := _main(t, "cmclick")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var at := _at(m, id)
		t.check(m.selection.colonist_at(at) == 0, "nobody stands in front of the shelter")
		Rig.button(m, at, true)
		Rig.frames(m, 2, FRAME)
		t.check(m.selected_id == 0, "nothing opens while the button is down")
		Rig.button(m, at, false)
		t.check(m.selected_id == id and m.hud_colony.panel.visible, "a short click opens its panel (selected %d)" % m.selected_id)
		t.check(m.command.active, "still in Command mode")
	Rig.done(m)

func scene_test_clicks_command_mode_hold_takes_down(t) -> void:
	var w := _main(t, "cmhold")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var at := _at(m, id)
		Rig.button(m, at, true)
		Rig.frames(m, int(round(m.DECON_HOLD_S * 0.6 / FRAME)), FRAME)
		t.check(m.my_colony().building(id) != null and m.decon_t > 0.0, "the ring fills, the building still stands (%.2f)" % m.decon_t)
		Rig.frames(m, int(round(m.DECON_HOLD_S * 0.6 / FRAME)), FRAME)
		Rig.steps(m, 3)
		t.check(m.my_colony().building(id) == null, "held %.1f s: the building is gone" % m.DECON_HOLD_S)
		Rig.button(m, at, false)
		t.check(m.selected_id == 0, "letting go then opens nothing")
	Rig.done(m)

func test_clicks_command_mode_hint_says_it(t) -> void:
	t.check(Command.HINT_IDLE.contains("Click a building: open it"), "the hint line names it (%s)" % Command.HINT_IDLE)
