extends RefCounted
## Lane v030-clicks item 7: the panel says "Hold left click to remove it" and in Build mode a hold now does that. Red
## before: game/build_mode.gd handle_input opened the panel on the press itself (main.use_building) and never started the
## hold, so nothing was ever taken down there; a drag that began on a building did not pan either.

const Defs = preload("res://sim/defs.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const Sim = preload("res://sim/sim.gd")

const VP := Vector2i(1280, 720)
const FRAME := 0.05

func _main(t, tag: String) -> Array:
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	var m = Rig.main_at(t, tag, VP, s)
	var id: int = Rig.built(t, m, "shelter")
	Rig.settle(m)
	Rig.build_mode(t, m)
	return [m, id]

func _at(m, id: int) -> Vector2:
	var b = m.my_colony().building(id)
	return m.tile_to_screen(Vector2i(b.x, b.y))

func _hold(m, at: Vector2, secs: float) -> void:
	Rig.button(m, at, true)
	Rig.frames(m, int(round(secs / FRAME)), FRAME)

func scene_test_clicks_build_mode_short_click_opens(t) -> void:
	var w := _main(t, "bmclick")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var at := _at(m, id)
		_hold(m, at, 0.1)
		t.check(m.selected_id == 0, "nothing opens while the button is down")
		Rig.button(m, at, false)
		t.check(m.selected_id == id and m.hud_colony.panel.visible, "a short click opens its panel (selected %d)" % m.selected_id)
		Rig.frames(m, 50, FRAME)
		Rig.steps(m, 3)
		t.check(m.my_colony().building(id) != null, "and the building stands")
		t.check(m.build_mode.is_active(), "still in Build mode")
	Rig.done(m)

func scene_test_clicks_build_mode_hold_takes_down(t) -> void:
	var w := _main(t, "bmhold")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var at := _at(m, id)
		var tile: Vector2i = m.screen_to_tile(at)
		_hold(m, at, m.DECON_HOLD_S * 0.6)
		t.check(m.my_colony().building(id) != null and Rig.queued(m, "deconstruct").is_empty(), "not before the ring is full")
		t.check(m.decon_t > 0.0, "the ring fills (%.2f)" % m.decon_t)
		Rig.frames(m, int(round(m.DECON_HOLD_S * 0.6 / FRAME)), FRAME)
		Rig.steps(m, 3)
		t.check(m.my_colony().building(id) == null and m.building_at(tile) == 0, "held %.1f s: the building is gone from the world" % m.DECON_HOLD_S)
		Rig.button(m, at, false)
		t.check(m.selected_id == 0 and not m.hud_colony.panel.visible, "letting go then opens nothing")
	Rig.done(m)

func scene_test_clicks_build_mode_hold_let_go_early(t) -> void:
	var w := _main(t, "bmearly")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var at := _at(m, id)
		_hold(m, at, 1.0)
		Rig.button(m, at, false)
		t.check(m.selected_id == 0, "a hold let go early is a change of mind: nothing opens")
		Rig.frames(m, 50, FRAME)
		Rig.steps(m, 3)
		t.check(m.my_colony().building(id) != null, "and nothing is taken down")
	Rig.done(m)

func scene_test_clicks_build_mode_drag_pans(t) -> void:
	var w := _main(t, "bmdrag")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var at := _at(m, id)
		var to := at + Vector2(60, 20)
		Rig.button(m, at, true)
		Rig.frames(m, 2, FRAME)
		m.mouse_override = to
		Rig.frames(m, 45, FRAME)                 # longer than the hold: the pan carries the building under the cursor
		t.check(_at(m, id).distance_to(to) < 24.0, "the ground came with the cursor (%s, cursor %s)" % [_at(m, id), to])
		Rig.button(m, to, false)
		t.check(m.selected_id == 0, "a drag opens nothing")
		Rig.steps(m, 3)
		t.check(m.my_colony().building(id) != null, "and takes nothing down")
	Rig.done(m)

## The supply crate can't be removed: a hold does nothing, the click still opens it.
func scene_test_clicks_build_mode_crate_stays(t) -> void:
	var w := _main(t, "bmcrate")
	var m = w[0]
	var crate: int = int(m.my_colony().buildings[0].id)
	t.check(String(m.my_colony().building(crate).kind) == "crate", "the first building is the crate")
	var at := _at(m, crate)
	Rig.button(m, at, true)
	t.check(m._left_mode != "decon", "no ring on the crate")
	Rig.frames(m, 3, FRAME)
	Rig.button(m, at, false)
	t.check(m.storage_screen.is_open(), "a click opens its goods")
	Rig.done(m)
