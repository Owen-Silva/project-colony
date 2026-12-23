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

## Two towns, and I am the second player: the window shows MY goods and MY people, packs them, and the ship takes them out
## of my town. (It once read player 0's town, so a guest saw the host's goods and every settler was refused.) And with no
## colony on this world it says so, and only my hero can go.
func scene_test_space_load_as_guest(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.me_flag = "1"
	var at: String = TCV._tmp(t) + "space_orders_guest/"
	m.save_dir = at + "saves/"
	m.worlds_dir = at + "worlds/"
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var w = Det._town(4242)
	w.add_player("Sam", "", 1)
	m._attach(w)
	m._process(0.016)
	var s = m.sim
	t.check(m.me == 1 and s.players.size() == 2, "setup: I am player 1 of 2")
	var town: Dictionary = Rig.town(s, 1, 6)
	t.check(not town.is_empty(), "setup: room for my launch pad")
	if m.me == 1 and not town.is_empty():
		_guest(t, m, s, int(town.pad.id))
	sv.queue_free()
	GameTheme.ui_scale = keep

func _guest(t, m, s, pad: int) -> void:
	var ls = m.space_ui.load_screen
	var mine = s.player(1).colony
	var his = s.player(0).colony
	his.stock[Defs.Res.LOGS] = 3
	mine.stock[Defs.Res.LOGS] = 90
	ls.open(m.uni, s, 1, pad, -1)
	t.check(ls._have(Defs.Res.LOGS, ls.aboard()) == ls.Manifest.free_goods(mine, Defs.Res.LOGS) and ls._have(Defs.Res.LOGS, ls.aboard()) > 3,
		"my logs, not the host's 3: %d" % ls._have(Defs.Res.LOGS, ls.aboard()))
	var ids: Array = mine.agents.map(func(a): return int(a.id))
	t.check(not ls._can.is_empty() and ls._can.all(func(id): return id in ids), "my people can go, not the host's: %s of %s" % [ls._can, ids])
	var theirs: int = his.agents.size()
	if _press(t, m, "PackBase") and _press(t, m, "LoadShip"):
		var want: Dictionary = ls.plan.duplicate(true)
		m.uni.step()
		var ships: Array = m.uni.ships(1)
		t.check(ships.size() == 1 and m.uni.ships(0).is_empty(), "one ship, and it is mine")
		if ships.size() == 1:
			t.check(int(want.people) == 4 and int(ships[0].people) == 4, "my 4 settlers are aboard: %d of %d" % [int(ships[0].people), int(want.people)])
			var logs := 0
			for g in ships[0].goods:
				logs += int(g[1]) if int(g[0]) == Defs.Res.LOGS else 0
			t.check(logs == int(want.goods.get(Defs.Res.LOGS, 0)) and logs > 3, "and my logs: %d" % logs)
		t.check(mine.agents.size() == ids.size() - 4 and his.agents.size() == theirs, "they left my town, nobody left the host's")
	# no colony of mine in this world: plain words, no goods, nobody to pick, my hero may still go
	var p = s.player(1)
	p.colony = null
	ls.open(m.uni, s, 1, -7, -1)
	t.check(ls.is_open() and ls._can.is_empty() and ls._have(Defs.Res.LOGS, ls.aboard()) == 0, "no colony: nothing of the host's to pick")
	t.check(ls.none_lbl.visible and ls.none_lbl.text == ls.NO_TOWN and ls.crew_note.text == ls.NO_TOWN, "it says why: %s / %s" % [ls.none_lbl.text, ls.crew_note.text])
	t.check(ls.crew_plus.disabled and ls.crew_plus.tooltip_text == ls.NO_TOWN and not ls.hero_btn.disabled, "nobody to add, but my hero can go")
	ls.close()
	p.colony = mine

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
