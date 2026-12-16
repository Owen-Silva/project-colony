extends RefCounted
## fs-draw: colony_view draws every actor/building shadow from ONE canvas item (ShadowBatch), placed right after the
## holder (hidden on the rendering server) so the draw order is unchanged; the holder keeps the sprites (game code is untouched) and the old
## path (one canvas item per shadow) is one flag away. Views built without a parent keep the old path.

const Sim = preload("res://sim/sim.gd")
const ColonyView = preload("res://game/colony_view.gd")

func test_fs_draw_shadow_batch_wiring(t) -> void:
	var s = Sim.new()
	s.new_game(31337)
	var root := Node2D.new()
	var shadows := Node2D.new()
	var ysort := Node2D.new()
	var amb := Node2D.new()
	root.add_child(shadows)
	root.add_child(ysort)
	root.add_child(amb)
	var cv = ColonyView.new()
	cv.sim = s
	cv.attach(ysort, shadows, amb)
	var b: Node2D = cv._shadow_batch
	t.check(b != null and b.get_parent() == root and b.get_index() == shadows.get_index() + 1,
		"the batch sits right after the holder (same draw-order slot)")
	t.check(cv.shadow_batch and b.visible and shadows.visible and cv._hero_shadow.visible,
		"batch on: batch shown; the holder node stays visible (hidden on the server only), so its sprites stay visible in tree for game code")
	t.check(cv._hero_shadow.get_parent() == shadows, "the sprites stay in the holder")
	cv.shadow_batch = false
	t.check(not cv.shadow_batch and shadows.visible and not b.visible, "batch off: the old path (batch hidden)")
	cv.shadow_batch = true
	t.check(cv.shadow_batch and b.visible, "batch back on")
	root.free()
	cv.free()

func test_fs_draw_no_parent_keeps_old_path(t) -> void:
	var cv = ColonyView.new()
	cv.shadows = Node2D.new()
	cv.shadow_batch = true
	t.check(cv._shadow_batch == null and not cv.shadow_batch and cv.shadows.visible, "no batch without a parent")
	cv.shadows.free()
	cv.free()
