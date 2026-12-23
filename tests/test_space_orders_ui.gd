extends RefCounted
## SPACE: the ship's buttons in a game with one player, through the real main: the loading screen's own Load button puts a
## ship on the pad while there is only the home planet. (Ship orders belong to the Universe; main once put them in the
## planet's own queue, where nobody reads them.)

const Defs = preload("res://sim/defs.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const TCV = preload("res://tests/test_citizen_view.gd")
const Det = preload("res://tests/test_lockstep_det.gd")
const GameTheme = preload("res://ui/game_theme.gd")

func _press(t, m, name: String) -> bool:
	var b := m.space_ui.load_screen.root.find_child(name, true, false) as Button
	var ok: bool = b != null and b.is_visible_in_tree() and not b.disabled
	t.check(ok, "the button %s can be pressed" % name)
	if not ok:
		return false
	b.pressed.emit()
	return true

func scene_test_space_load_at_home(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var at: String = TCV._tmp(t) + "space_orders/"
	m.save_dir = at + "saves/"
	m.worlds_dir = at + "worlds/"
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._attach(Det._town(4242))
	m._process(0.016)
	var s = m.sim
	var town: Dictionary = Rig.town(s)
	t.check(not town.is_empty(), "setup: room for a launch pad")
	if not town.is_empty():
		_round(t, m, s, int(town.pad.id))
	sv.queue_free()
	GameTheme.ui_scale = keep

func _round(t, m, s, pad: int) -> void:
	var ls = m.space_ui.load_screen
	t.check(not m.uni.has_space() and m.uni.ships(m.me).is_empty(), "one planet and no ship")
	ls.open(m.uni, s, m.me, pad, -1)
	if not _press(t, m, "PackBase") or not _press(t, m, "LoadShip"):
		return
	var want: Dictionary = ls.plan.duplicate(true)
	m.uni.step()
	var ships: Array = m.uni.ships(m.me)
	t.check(ships.size() == 1, "one ship on the pad, not %d" % ships.size())
	if ships.size() != 1:
		return
	var n := 0
	for g in ships[0].goods:
		n += int(g[1])
	var goods := 0
	for g in want.goods.values():
		goods += int(g)
	t.check(int(ships[0].people) == int(want.people) and n == goods and goods > 0, "it holds the plan: %d settlers, %d of %d goods" % [int(ships[0].people), n, goods])
	# and the order for a colony still goes to the colony's own planet
	var q: int = s._queue.size()
	m._enq({"type": "speed", "tick": s.tick, "speed": 1})
	t.check(s._queue.size() == q + 1, "any other order is in the planet's queue")
