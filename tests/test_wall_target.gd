extends RefCounted
## v0.2.0 QA: hovering a palisade piece in reach. world.blocked holds Colony.WALL_BLOCK (-1) there, so
## main.building_at() is non-zero while the colony has no such building; _update_target used to read
## .x off null every frame (SCRIPT ERROR, outline frozen). Now it falls through like open ground.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir: String = OS.get_user_data_dir() + "/test_wall_target/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(4242)
	m._attach(s)
	m._process(0.016)
	return m

func scene_test_wall_piece_under_cursor_no_null(t) -> void:
	var m = _new_main(t)
	var h: Vector2i = m.sim.hero_tile()
	var p := h + Vector2i(1, 0)
	var k = Defs.tkey(p.x, p.y)
	var had = m.sim.world.blocked.get(k)
	m.sim.world.blocked[k] = Colony.WALL_BLOCK
	t.check(m.building_at(p) == Colony.WALL_BLOCK, "building_at on a wall piece is %d, want WALL_BLOCK" % m.building_at(p))
	var sp: Vector2 = m.tile_to_screen(p) + Vector2(3, 3)
	m.mouse_override = sp
	t.check(m.screen_to_tile(sp) == p, "cursor maps to %s, want %s" % [m.screen_to_tile(sp), p])
	# Sentinel: if _update_target aborts on the null building, this stale outline stays.
	m.target.set_target(true, Vector2i(7, 7), Vector2i.ONE, "use")
	m._update_target()
	t.check(not (m.target.on and m.target.tile == Vector2i(7, 7) and m.target.kind == "use"),
		"_update_target aborted on a wall piece (stale outline kept)")
	t.check(not (m.target.on and m.target.kind == "use"), "a wall piece got a 'use' outline")
	if had == null:
		m.sim.world.blocked.erase(k)
	else:
		m.sim.world.blocked[k] = had
	m.queue_free()

## v0.2.0 QA: F1 hides the HUD, but the economy window's big-news toast ("X went bankrupt...") lives outside the
## HUD and stayed on screen (run-4 army marketing frames). main._process now hides it while F1 is on.
func scene_test_f1_hides_econ_news_toast(t) -> void:
	var m = _new_main(t)
	t.check(m.econ_screen != null and m.econ_screen.toast != null, "economy window has a toast")
	if m.econ_screen == null or m.econ_screen.toast == null:
		m.queue_free()
		return
	m.hud_hidden = false
	m.econ_screen.show_toast("Test Mill went bankrupt: test; 3 jobs lost.")
	m._process(0.016)
	t.check(m.econ_screen.toast.visible, "news toast shows with the HUD on")
	m.hud_hidden = true
	m._process(0.016)
	t.check(not m.econ_screen.toast.visible, "news toast still visible under F1")
	m.econ_screen.show_toast("Second item under F1")
	m._process(0.016)
	t.check(not m.econ_screen.toast.visible, "news toast shown under F1 stays visible")
	m.hud_hidden = false
	m.queue_free()
