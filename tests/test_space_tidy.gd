extends RefCounted
## Lane space-tidy: small leftovers of the space part.

const Defs = preload("res://sim/defs.gd")
const Flights = preload("res://sim/space/flights.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SpaceView = preload("res://game/space_view.gd")

func _main_at(t, vp := Vector2i(1280, 720)):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "space_tidy_saves/"
	m.worlds_dir = t.tmp_dir + "space_tidy_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._update_hud()
	return m

## Red without SpaceView.settle() in game/main.gd _exit_tree: the worker outlives the game.
func scene_test_space_tidy_closing_waits_for_the_pad_pictures(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	SpaceView.finish()                    # a worker of the game's own, if there is one, is done
	SpaceView._tex = {}                   # as in a game that has not seen a pad yet
	t.check(not SpaceView.ready() and SpaceView._task >= 0, "setup: the worker draws")
	var id: int = SpaceView._task
	var t0 := Time.get_ticks_msec()
	var sv: Node = m.get_parent()
	t.root.remove_child(sv)
	var ms := Time.get_ticks_msec() - t0
	print("SPACETIDY closing with the worker at work took %d ms" % ms)
	t.check(SpaceView._task == -1, "nobody waited for worker %d" % id)
	if SpaceView._task >= 0:
		SpaceView.finish()
	sv.queue_free()
	GameTheme.ui_scale = keep
	t0 = Time.get_ticks_msec()
	SpaceView.finish()                    # the next game has its pictures
	print("SPACETIDY all pictures of the pad took %d ms" % (Time.get_ticks_msec() - t0))
	t.check(SpaceView.ready() and SpaceView._tex.has("rocket"), "drawn again")
