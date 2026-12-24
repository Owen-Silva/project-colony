extends RefCounted
## Lane v030-clicks item 8: a right click opens my own building from any distance on the screen (its panel only reads and
## gives orders); a storage's goods still need the hero near, and the game says so. Red before: game/main.gd _right_press
## asked _dist(t) <= PLACE_REACH for every building, so a far one only closed whatever was open, without a word.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const VP := Vector2i(1280, 720)
const LO := 11                   # tiles from the hero: past PLACE_REACH (8) and past the storage's own reach (8 + 2)
const HI := 15

func _main(t, tag: String):
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	var m = Rig.main_at(t, tag, VP, s)
	m._set_zoom(1.0)                 # the view a player steps to with Ctrl+wheel: 20 tiles each way
	Rig.settle(m)
	return m

## Build `kind` finished LO..HI tiles from the hero and on the screen, clear of the cards at its edges.
func _far(t, m, kind: String) -> int:
	var c = m.my_colony()
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 5000)
	var h: Vector2i = m.my_hero_tile()
	var r: Rect2 = Rect2(m.get_viewport().get_visible_rect()).grow_individual(-130, -90, -130, -120)
	for d in range(LO, HI + 1):
		for dy in range(-d, d + 1):
			for dx in range(-d, d + 1):
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if m._dist(p) != d or not r.has_point(m.tile_to_screen(p)) or c.placement_error(kind, p.x, p.y) != "":
					continue
				var id: int = c.place(kind, p.x, p.y)
				if id > 0:
					c.complete(c.building(id))
					Rig.settle(m)
					t.check(m._dist(p) > m.PLACE_REACH + 2, "a %s stands %d tiles from the hero" % [kind, d])
					return id
	t.check(false, "room for a far %s" % kind)
	return 0

func _tile(m, id: int) -> Vector2i:
	var b = m.my_colony().building(id)
	return Vector2i(b.x, b.y)

func scene_test_clicks_right_click_opens_a_far_building(t) -> void:
	var m = _main(t, "rcfar")
	var id := _far(t, m, "shelter")
	if id > 0:
		Rig.click_tile(m, _tile(m, id), MOUSE_BUTTON_RIGHT)
		t.check(m.selected_id == id and m.hud_colony.panel.visible, "a right click opens the far shelter's panel (selected %d)" % m.selected_id)
		var h: Vector2i = m.my_hero_tile()
		Rig.click_tile(m, h, MOUSE_BUTTON_RIGHT)
		t.check(m.selected_id == 0 and not m.hud_colony.panel.visible, "a right click on open ground closes it")
	Rig.done(m)

func scene_test_clicks_right_click_far_storage_says_walk_closer(t) -> void:
	var m = _main(t, "rcstore")
	var id := _far(t, m, "storage")
	if id > 0:
		Rig.click_tile(m, _tile(m, id), MOUSE_BUTTON_RIGHT)
		t.check(not m.storage_screen.is_open(), "a far storage keeps its goods shut")
		t.check(m.hud.toast_text() == "Walk closer to open it", "and says why ('%s')" % m.hud.toast_text())
	Rig.done(m)

func scene_test_clicks_right_click_near_storage_opens(t) -> void:
	var m = _main(t, "rcnear")
	var id: int = Rig.built(t, m, "storage")
	if id > 0:
		Rig.settle(m)
		Rig.click_tile(m, _tile(m, id), MOUSE_BUTTON_RIGHT)
		t.check(m.storage_screen.is_open(), "a storage near the hero opens its goods")
		Rig.frames(m, 5)
		t.check(m.storage_screen.is_open(), "and stays open")
	Rig.done(m)
