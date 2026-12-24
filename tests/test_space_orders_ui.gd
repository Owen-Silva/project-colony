extends RefCounted
## SPACE: the ship's buttons in a game with one player, through the real main: the loading screen's own Load button puts a
## ship on the pad while there is only the home planet. (Ship orders belong to the Universe; main once put them in the
## planet's own queue, where nobody reads them.)

const Defs = preload("res://sim/defs.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const TCV = preload("res://tests/test_citizen_view.gd")
const Det = preload("res://tests/test_lockstep_det.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Commands = preload("res://sim/commands.gd")
const SpaceUi = preload("res://game/space_ui.gd")
const Fly = preload("res://tests/test_space_flights.gd")
const ShipTest = preload("res://tests/test_space_ship.gd")

func _press(t, m, name: String) -> bool:
	var b := m.space_ui.load_screen.root.find_child(name, true, false) as Button
	var ok: bool = b != null and b.is_visible_in_tree() and not b.disabled
	t.check(ok, "the button %s can be pressed" % name)
	if not ok:
		return false
	b.pressed.emit()
	return true

func scene_test_space_load_at_home(t) -> void:
	_with_town(t, "space_orders/", _round)

## The real main around a town with a full rocket on its pad.
func _with_town(t, dir: String, run: Callable) -> void:
	var keep: int = GameTheme.ui_scale
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var at: String = TCV._tmp(t) + dir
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
		run.call(t, m, s, int(town.pad.id))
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

## "Pack for a new base" in a town that has too little: it says of what, until the plan is changed by hand.
func scene_test_space_pack_says_short(t) -> void:
	_with_town(t, "space_pack/", _pack)

func _pack(t, m, s, pad: int) -> void:
	var ls = m.space_ui.load_screen
	ls.open(m.uni, s, m.me, pad, m.uni.target())
	_press(t, m, "PackBase")
	t.check(ls.short_lbl.text == "" and not ls.short_lbl.visible, "a town with enough: no red words, not '%s'" % ls.short_lbl.text)
	ls.close()
	var stock = s.colony.stock.duplicate()
	for r in ls.FOODS:
		s.colony.stock[r] = 0
	s.colony.stock[Defs.Res.BREAD] = 40
	s.colony.stock[Defs.Res.LOGS] = 10
	ls.open(m.uni, s, m.me, pad, m.uni.target())
	t.check(not ls.short_lbl.visible, "nothing is said before the button")
	_press(t, m, "PackBase")
	t.check(ls.short_lbl.is_visible_in_tree() and ls.short_lbl.text == "Not enough in town. Food: 40 of 100. Logs: 10 of 80.", "it says what is short: '%s'" % ls.short_lbl.text)
	t.check(int(ls.plan.goods.get(Defs.Res.BREAD, 0)) == 40 and int(ls.plan.goods.get(Defs.Res.LOGS, 0)) == 10, "all there is goes along: %s" % [ls.plan])
	ls.refresh(m.uni, s)
	t.check(ls.short_lbl.visible, "it stays")
	_press(t, m, "CrewMinus")
	t.check(not ls.short_lbl.visible, "a change by hand takes it away")
	ls.close()
	for r in stock.size():
		s.colony.stock[r] = stock[r]

## Launch on the planet away, with settlers aboard and the hero beside the ship: it asks before it leaves him there.
func scene_test_space_stay_behind(t) -> void:
	_with_town(t, "space_stay/", _stay)

func _stay(t, m, _s, pad: int) -> void:
	var u = m.uni
	var ui = m.space_ui
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"hero": true, "people": Fly._people(u, 4)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	m._process(0.016)
	t.check(ui.here() == to and u.where(0) == to, "I stand on the other planet: %d, %d" % [ui.here(), u.where(0)])
	var ask = m.mp_confirm
	var who: int = int(u.bodies[to].player(0).colony.agents[0].id)
	Fly._do(u, Commands.space_load(0, -id, {"people": [who]}), 0, to)
	t.check(ui._left_behind(id, to, 0) and not ui._left_behind(id, 0, to), "only on the way home")
	var btn: Button = ui.card.row.launch_btn
	for yes in [false, true]:
		ui.open_ship(id)
		t.check(btn.is_visible_in_tree() and not btn.disabled, "Launch can be pressed: '%s'" % ui.card.row.flight_why.text)
		btn.pressed.emit()
		t.check(ask.is_open() and ask.title_label.text == SpaceUi.STAY % u.body_name(to) and ask.body_label.text == SpaceUi.STAY_WHY, "it asks: '%s'" % ask.title_label.text)
		u.step()
		t.check(int(u.ship(id).phase) == 0, "nothing leaves before the answer")
		(ask.yes_btn if yes else ask.no_btn).pressed.emit()
		u.step()
		t.check(not ask.is_open() and int(u.ship(id).phase) == (1 if yes else 0), "answer %s: %s" % [yes, u.ship(id)])
	t.check(u.where(0) == to, "he stayed there")
	# The same ship over the full town there, sent back from the travel map.
	ShipTest._grow(u.bodies[to], 0, Defs.POP_MAX + 1)
	var r: Dictionary = u.fleet.ship(id)
	r["from"] = 0
	r.to = to
	r.t1 = u.tick
	t.check(u.ship(id).full, "it waits: %s" % [u.ship(id)])
	ui.space_map.ship_pressed.emit(id)
	t.check(ask.is_open(), "Send it back asks too")
	ask.yes_btn.pressed.emit()
	u.step()
	t.check(int(u.ship(id).phase) == 1 and int(u.ship(id).to) == 0, "and goes: %s" % [u.ship(id)])
