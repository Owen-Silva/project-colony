extends RefCounted
## Lane join-6 (J6B-2): the world is loaded again when somebody joins. Every window that holds the Sim follows the new one,
## and what the player had open or put away stays as it was. Through main._net_attached, as a session does it.

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const BoardPanel = preload("res://ui/transport/board_panel.gd")
const AS = preload("res://tests/test_army_screen.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TH = preload("res://tests/test_held_towns.gd")
const View = preload("res://tests/test_mp_view.gd")

## A town falls after a friend joined: its paper comes, its button reaches the world that runs, and one put away stays away.
func scene_test_reattach_town_paper(t) -> void:
	var w := TH._fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var before = TF._copy(s)
	before.held_towns.asks.clear()
	var m = View.new()._new_main(t)
	m._attach(before, true)
	var p = m.army_overlay.town
	p._process(1.0)
	t.check(not p.is_open(), "no town fell yet")
	m._net_attached(s, false)
	t.check(m.sim == s and p.sim == s and m.army_overlay.sim == s, "the town cards read the world that runs")
	p._process(1.0)
	t.check(p.is_open() and p.paper and p.sid == sid, "the paper of the town that fell comes by itself")
	if p.is_open():
		p.card.find_child("TownLater", true, false).pressed.emit()
	var b = TF._copy(s)
	m._net_attached(b, false)
	p._process(1.0)
	t.check(p.sim == b and not p.is_open(), "put away, it stays away when one more joins")
	t.check(p.open(sid), "he opens it himself")
	var c = TF._copy(b)
	m._net_attached(c, false)
	t.check(p.is_open() and p.sid == sid, "open, it stays open")
	p.card.find_child("TownKeep", true, false).pressed.emit()
	c.apply_due()
	t.check(c.held_towns.holder(sid) == 0 and b.held_towns.holder(sid) != 0, "Keep the town reaches the world that runs")
	m.queue_free()

## A waypoint named while a friend joins is not lost.
func scene_test_reattach_waypoint_dialog(t) -> void:
	var s = View._mp_sim(2)
	var m = View.new()._new_main(t)
	m._attach(s, true)
	var h: Vector2i = s.players[0].colony.home
	m.wp_dialog.open_new(m.sim, h.x + 5, h.y)
	m.wp_dialog.edit.text = "Meet here"
	var b = TF._copy(s)
	m._net_attached(b, false)
	t.check(m.wp_dialog.is_open() and m.wp_dialog.edit.text == "Meet here", "the box stays as he typed it")
	m.wp_dialog.save()
	b.apply_due()
	t.check(b.players[0].explore.waypoints.any(func(k): return String(k.name) == "Meet here"), "the waypoint is in the world that runs")
	m.queue_free()

## The card of a wall piece, and the windows of the docks and the letters.
func scene_test_reattach_other_windows(t) -> void:
	var s = AS._with_barracks(6161)[0]
	s.colony.tech.unlock_all(true)
	var at := AS._spot(s.colony, "campfire")
	t.check(at.x >= 0 and s.colony.walls.place(at.x, at.y, "stone_wall", AD.player_faction(0), 0) == "", "setup: a wall")
	var m = View.new()._new_main(t)
	m._attach(s, true)
	m._net_attached(TF._copy(s), false)   # (the letters come with the session)
	var insp = m.army_overlay.inspector
	t.check(insp.open(m.sim, m.me, at.x, at.y), "the wall's card opens")
	var row = m.hud_colony.ports_row
	row.lines_win = LinesPanel.new()
	row.board_win = BoardPanel.new()
	for win in [row.lines_win, row.board_win]:
		win.visible = false
		m.hud_colony.add_child(win)
		win.sim = m.sim
	m.letters_ui.write_dialog.sim = m.sim
	var b = TF._copy(m.sim)
	var piece: Array = [int(b.colony.walls.hp_at(at.x, at.y))]
	b.colony.walls.remove(at.x, at.y)
	m._net_attached(b, false)
	for win in [insp, row.lines_win, row.board_win, m.letters_ui.write_dialog]:
		t.check(win.sim == b, "%s reads the world that runs" % win.get_script().resource_path)
	insp._process(1.0)
	t.check(piece[0] > 0 and not insp.is_open(), "the wall is gone there: its card closes")
	m.queue_free()
