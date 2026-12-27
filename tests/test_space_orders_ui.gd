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
const PadTest = preload("res://tests/test_space_pad.gd")
const Pad = preload("res://sim/space/pad.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Census = preload("res://sim/space/census.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Flights = preload("res://sim/space/flights.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Screens = preload("res://tests/test_uifix_screens.gd")
const ClicksRig = preload("res://tests/clicks_rig.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Rest = preload("res://sim/space/rest.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const BoardPanel = preload("res://ui/transport/board_panel.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")

## As ClicksRig.settle(), with what the game's clock does four times a second: it writes the panels and places the news again.
static func _look(m) -> void:
	for i in 3:
		m._update_hud()
		ClicksRig.settle(m)
	m._update_hud()

## _look() for a window that changes its size. A frame also measures wrapped labels again at their new width and lets the
## window's root shrink; a synchronous test gets neither, so the panel stood in the middle of the size before.
static func _look_sized(m) -> void:
	for i in 3:
		_look(m)
		Screens._layout(m.space_ui.load_screen.root)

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
	# soldiers: only my own squad is on the list
	ShipTest._grow(s, 0, 10)
	ShipTest._grow(s, 1, 10)
	var host_sq: int = ShipTest._squad(s, 0, 1, 2, 700, [0, 1])
	var my_sq: int = ShipTest._squad(s, 1, 1, 3, 700, [0, 1])
	t.check(host_sq >= 0 and my_sq >= 0, "setup: a squad for each of us")
	ls.open(m.uni, s, 1, pad, -1)
	t.check(ls._my_squads() == [my_sq] and _squad_rows(ls) == [my_sq], "my squad %d and not the host's %d: %s" % [my_sq, host_sq, _squad_rows(ls)])
	ls.close()
	# "Pack for a new base" took my hero aboard, so he can't step on a second ship; let off, he can
	t.check(m.uni.ships(1).size() == 1 and bool(m.uni.ships(1)[0].hero), "my hero is on my ship: %s" % [m.uni.ships(1)])
	Fly._do(m.uni, Commands.space_unload(0, pad), 1)
	t.check(m.uni.where(1) == m.uni.id_of(s) and s.player(1).present, "and off again: on planet %d" % m.uni.where(1))
	# no colony of mine in this world: plain words, no goods, nobody to pick, my hero may still go
	var p = s.player(1)
	p.colony = null
	ls.open(m.uni, s, 1, -7, -1)
	t.check(ls.is_open() and ls._can.is_empty() and ls._have(Defs.Res.LOGS, ls.aboard()) == 0, "no colony: nothing of the host's to pick")
	t.check(ls.none_lbl.visible and ls.none_lbl.text == ls.NO_TOWN and ls.crew_note.text == ls.NO_TOWN, "it says why: %s / %s" % [ls.none_lbl.text, ls.crew_note.text])
	t.check(ls.crew_plus.disabled and ls.crew_plus.tooltip_text == ls.NO_TOWN, "nobody to add: '%s'" % ls.crew_plus.tooltip_text)
	t.check(not ls.hero_btn.disabled, "but my hero can go: '%s' on planet %d, here %s, down %s" % [ls.hero_btn.tooltip_text, m.uni.where(1), p.present, p.hero.down])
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

## On a phone every word, number and button of the loading screen can be seen and pressed with a thumb; the desktop page
## comes back as it was.
func scene_test_space_load_on_a_phone(t) -> void:
	_with_town(t, "space_phone/", _phone)

const PHONES: Array[Vector2i] = [Vector2i(320, 568), Vector2i(393, 852), Vector2i(568, 320)]

static func _drawn(c: Node, out: Array) -> Array:
	if c is Control and not (c as Control).is_visible_in_tree():
		return out
	if (c is Label and c.text != "") or c is Button or c is ProgressBar or c is TextureRect:
		out.append(c)
	for ch in c.get_children():
		_drawn(ch, out)
	return out

static func _rects(ls) -> Array:
	return _drawn(ls.panel, []).map(func(c): return [String(c.name), c.get_global_rect()])

func _phone(t, m, s, pad: int) -> void:
	var ls = m.space_ui.load_screen
	ShipTest._grow(s, 0, 30)
	var four: int = ShipTest._squad(s, 0, 1, 4, 700, [0, 1])
	var nine: int = ShipTest._squad(s, 0, 1, 9, 700, [0, 1])
	t.check(four >= 0 and nine >= 0, "setup: squads of 4 and 9")
	for r in Defs.RES_COUNT:                  # every good has its line, with long numbers
		s.colony.stock[r] = 215000 + r
	for r in ls.FOODS:
		s.colony.stock[r] = 0
	s.colony.stock[Defs.Res.BREAD] = 40
	s.paused = true                           # the numbers stand still
	ls.open(m.uni, s, m.me, pad, m.uni.target())
	_press(t, m, "PackBase")
	_press_squad(t, ls, four)
	_press(t, m, "PackBase")                  # its words went with the change by hand
	_look_sized(m)
	var desk := _rects(ls)
	var k0 := float(GameTheme.ui_scale)
	print("SAY loading screen 1280x720: %s, scale %s" % [ls.panel.get_global_rect(), k0])
	for vp in PHONES:
		(m.get_viewport() as SubViewport).size = vp
		_look_sized(m)
		_on_phone(t, ls, vp)
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(568, 320), Vector2i(1280, 720)]:
		(m.get_viewport() as SubViewport).size = vp
		_look_sized(m)
	t.check(_rects(ls) == desk, "the desktop page is back as it was: %s, then %s" % [desk.slice(0, 6), _rects(ls).slice(0, 6)])
	ls.close()

## Where the engine draws a page's scroll bar: along its right edge, over the whole height. The bar itself can't be asked: it
## is put there in a deferred call, and before that it is a stub in the page's top left corner. No area = no bar shows.
static func _bar_at(p: ScrollContainer) -> Rect2:
	var bar := p.get_v_scroll_bar()
	if not bar.is_visible_in_tree():
		return Rect2()
	var r := p.get_global_rect()
	var w := bar.get_combined_minimum_size().x
	return Rect2(r.end.x - p.get_theme_stylebox(&"panel").get_margin(SIDE_RIGHT) - w, r.position.y, w, r.size.y)

func _on_phone(t, ls, vp: Vector2i) -> void:
	var view := Rect2(Vector2.ZERO, Vector2(vp))
	var frame: Rect2 = ls.panel.get_global_rect()
	print("SAY loading screen %s: %s" % [vp, frame])
	t.check(view.encloses(frame), "%s: the panel %s is on the screen" % [vp, frame])
	var all := _drawn(ls.panel, [])
	var names := all.map(func(c): return String(c.name))
	for want in ["BaseLine", "BaseShort", "SquadWhy", "LoadNote", "LoadShip", "CrewMinus", "LoadMore10_alloy"]:
		t.check(names.has(want), "%s: setup: %s shows" % [vp, want])
	var tap := GameTheme.px(20)
	var bad := []
	for c: Control in all:
		var on := view
		var bars := 0
		var p := c.get_parent()
		while p != ls.panel:                  # scrolled to it first
			if p is ScrollContainer:
				(p as ScrollContainer).ensure_control_visible(c)
				ClicksRig._sort(p)
			p = p.get_parent()
		p = c.get_parent()
		while p != ls.panel:
			if p is ScrollContainer:
				on = on.intersection((p as Control).get_global_rect())
				if (p as ScrollContainer).vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
					bars += 1
					var bar := _bar_at(p as ScrollContainer)
					if bar.intersects(c.get_global_rect()):
						bad.append("%s %s under the scroll bar %s" % [c.name, c.get_global_rect(), bar])
			p = p.get_parent()
		var r := c.get_global_rect()
		if not on.grow(0.5).encloses(r):
			bad.append("%s %s not in %s" % [c.name, r, on])
		if bars > 1:
			bad.append("%s: a scroll in a scroll" % c.name)
		if c is Button and (r.size.x < tap or r.size.y < tap):
			bad.append("%s %s too small for a thumb" % [c.name, r.size])
		if c is Label:
			var l := c as Label
			if l.get_visible_line_count() < l.get_line_count():
				bad.append("%s shows %d of %d lines" % [l.name, l.get_visible_line_count(), l.get_line_count()])
			for word in l.text.split(" "):
				if PixelFont.text_width(word) * float(GameTheme.ui_scale) * float(l.get_meta(&"gt_fs", 1)) > r.size.x + 0.5:
					bad.append("%s: '%s' is wider than its line" % [l.name, word])
	t.check(bad.is_empty(), "%s: %d faults of %d parts: %s" % [vp, bad.size(), all.size(), bad.slice(0, 8)])
	var page_bar := _bar_at(ls.page)
	t.check(page_bar.has_area(), "%s: setup: the page is longer than the screen and has its bar" % vp)
	for box: Control in ls._cols.get_children():   # the frames round the parts too
		t.check(box.get_global_rect().end.x <= page_bar.position.x + 0.5, "%s: the box %s ends before the scroll bar %s" % [vp, box.get_global_rect(), page_bar])
	# A good is one line of the table. At 320 there is no room for that: what it is on the first line, the four buttons with
	# the number between them on the second.
	var two := vp.x == 320
	var torn := []
	var right: float = ls.scroll.get_global_rect().end.x
	for w: Dictionary in ls.rows:
		if not w.n.is_visible_in_tree():
			continue
		var num: Rect2 = w.n.get_global_rect()
		var nm: Rect2 = w.cells[1].get_global_rect()
		for c: Control in [w.cells[0], w.have]:
			if absf(c.get_global_rect().get_center().y - nm.get_center().y) > 1.5:
				torn.append("%s is not beside the name" % c.name)
		var off: bool = nm.end.y > num.position.y + 0.5 if two else absf(nm.get_center().y - num.get_center().y) > 1.5
		if off:
			torn.append("%s %s, its number %s" % [w.cells[1].name, nm, num])
		var x := -INF
		for c: Control in [w.btns[0], w.btns[1], w.n, w.btns[2], w.btns[3]]:
			var r := c.get_global_rect()
			if absf(r.get_center().y - num.get_center().y) > 1.5 or r.position.x < x:
				torn.append("%s %s is out of line" % [c.name, r])
			x = r.end.x
		if vp.x < 500 and absf(x - right) > GameTheme.px(2):
			torn.append("%s ends at %s of %s" % [w.btns[3].name, x, right])
		if two and absf(w.btns[0].get_global_rect().position.x - w.cells[0].get_global_rect().position.x) > GameTheme.px(2):
			torn.append("%s does not start the line" % w.btns[0].name)
	t.check(torn.is_empty(), "%s: each good stands on %s: %s" % [vp, "two lines" if two else "one line", torn.slice(0, 6)])
	var broken: Array = ls.rows.filter(func(w): return w.have.is_visible_in_tree() and w.have.get_line_count() != 1)
	t.check(broken.is_empty(), "%s: 'in town' stays on one line: %s" % [vp, broken.slice(0, 4).map(func(w): return "%s %s" % [w.have.text, w.have.size])])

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
	t.check(ui._left_behind(id, to, -id) and not ui._left_behind(id, 0, -id), "never at home")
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

## Go up on the planet away, on the ship's card and as Send up in the view of the orbit: it asks as Launch does, and only
## when no other ship of mine there could take him.
func scene_test_space_go_up_asks(t) -> void:
	_with_town(t, "space_go_up/", _go_up_asks)

func _go_up_asks(t, m, _s, pad: int) -> void:
	var u = m.uni
	var ui = m.space_ui
	var ask = m.mp_confirm
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"hero": true, "people": Fly._people(u, 4)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	m._process(0.016)
	t.check(ui.here() == to and u.where(0) == to, "setup: I stand on the other planet")
	var btn: Button = ui.card.row.up_btn
	var town = u.bodies[to]
	var press := func(orbit: bool) -> void:
		if ask.is_open():
			ask._answer(false)
		if orbit:
			ui.open_orbit(to)
			var b := ui.orbit.root.find_child("OrbitUp%d" % id, true, false) as Button
			t.check(b != null and not b.disabled, "Send up can be pressed")
			if b != null:
				b.pressed.emit()
		else:
			ui.open_ship(id)
			t.check(btn.is_visible_in_tree() and not btn.disabled, "Go up can be pressed: '%s'" % btn.tooltip_text)
			btn.pressed.emit()
		u.step()
	var down := func(n: String) -> void:          # it went at once: back to the ground for the next look
		t.check(not ask.is_open() and int(u.ship(id).phase) == 1, "%s: no question, it goes: %s" % [n, u.ship(id)])
		var r: Dictionary = u.fleet.ship(id)
		r.ph = 0
		r["from"] = to
		r["pad"] = -id
		r["fuel"] = 1
		r.erase("stay")
	for orbit in [false, true]:
		var n := "Send up" if orbit else "Go up"
		press.call(orbit)
		t.check(ask.is_open() and ask.title_label.text == SpaceUi.STAY % u.body_name(to) and ask.body_label.text == SpaceUi.STAY_UP_WHY and ask.yes_btn.text == "Go up anyway",
			"%s asks: '%s' '%s'" % [n, ask.title_label.text, ask.body_label.text])
		t.check(int(u.ship(id).phase) == 0, "%s: nothing leaves before the answer" % n)
		ask.no_btn.pressed.emit()
		u.step()
		t.check(not ask.is_open() and int(u.ship(id).phase) == 0, "%s: Not now, and it stays" % n)
		press.call(orbit)
		ask.yes_btn.pressed.emit()
		u.step()
		down.call("%s anyway" % n)
		# another ship there that can fly: he can take that one
		var other: int = u.fleet.add(0, 0, to, u.tick)
		var o: Dictionary = u.fleet.ship(other)
		o["fuel"] = 1
		o["pad"] = -other
		press.call(orbit)
		down.call("%s beside another ship" % n)
		o["kind"] = 2                              # a platform never takes him anywhere
		press.call(orbit)
		t.check(ask.is_open(), "%s beside a platform asks" % n)
		ask.no_btn.pressed.emit()
		u.fleet.drop(other)
		# a rocket that stands ready on a pad there
		var at := PadTest._spot(town, 9, 9)
		var b := PadTest._add(town, "launch_pad", at.x, at.y)
		b["rk"] = {"s": Pad.STEPS.size(), "n": 0}
		press.call(orbit)
		down.call("%s beside a ready rocket" % n)
		b.rk["n"] = 0
		b.rk["s"] = 1
		press.call(orbit)
		t.check(ask.is_open(), "%s beside a rocket that is not built asks" % n)
		ask.no_btn.pressed.emit()
		town.player(0).colony._remove_building(b)
		# the ship is a platform itself
		u.fleet.ship(id)["kind"] = 2
		press.call(orbit)
		down.call("%s of a platform" % n)
		u.fleet.ship(id)["kind"] = 0
	# he is aboard: he goes along
	ui.orbit.close()
	Fly._do(u, Commands.space_load(0, -id, {"hero": true}), 0, to)
	t.check(u.where(0) == -id and not ui._left_behind(id, to, -id), "aboard nobody is left: %d" % u.where(0))

## The badge of speed and zoom stood over the dark that follows a flight.
func scene_test_space_badge_waits_for_the_dark(t) -> void:
	_with_town(t, "space_badge/", _badge)

func _badge(t, m, _s, _pad: int) -> void:
	var fl = m.space_ui.flight
	var badge: Label = m.hud.status_label
	_look(m)
	t.check(badge.visible and not fl.veil.visible, "setup: the badge is there")
	fl.hold()
	_look(m)
	t.check(fl.veil.visible and not badge.visible, "the sky is dark: no '%s' on it" % badge.text)
	fl.arrive()
	fl._process(0.05)
	t.check(fl.veil.visible and not badge.visible, "nor while the ground comes up")
	for i in 400:
		fl._process(0.05)
	t.check(not fl.veil.visible and badge.visible, "then it is back")
	fl.hold()
	fl.reset()
	t.check(badge.visible, "and after another game was opened")

## My news from two planets on one line of screen: each is read once, with its planet's name when I look elsewhere.
func scene_test_space_news_from_everywhere(t) -> void:
	_with_town(t, "space_news/", _news)

## Every line shown from now on, each as soon as the one before it is off the screen.
static func _shown(m) -> Array:
	var out: Array = []
	for i in 10:
		m.hud._toast_until = 0
		m._update_hud()
		if m.hud.toast_text() != "":
			out.append(m.hud.toast_text())
	m.hud._toast_until = 0
	return out

func _news(t, m, s, _pad: int) -> void:
	var to: int = m.uni.target()
	m.uni.add_body(to, Det._town(777))
	m._process(0.016)
	_shown(m)
	var land := func(): Fly._do(m.uni, Commands.space_land(0, 77, 1, 1))          # no such ship: refused with a word
	var named := func(): Fly._do(m.uni, {"type": "space_name", "tick": 0, "ship": 77, "name": 5})
	land.call()
	named.call()
	var said: Array = s.events.duplicate()
	t.check(said.size() == 2 and said[0] != said[1], "two answers where my hero stands: %s" % [said])
	if said.size() != 2:
		return
	s.events.clear()
	s.event_to.clear()
	named.call()
	var got := _shown(m)
	t.check(got == [said[1]], "I look at home: no name in front: %s" % [got])
	m.show_body(to)
	m._process(0.016)
	t.check(m.sim == m.uni.bodies[to], "now I look at the other planet")
	_shown(m)
	var home: String = m.uni.body_name(0) + ": "
	m.helper.events.clear()
	land.call()
	named.call()
	got = _shown(m)
	t.check(got == [home + said[0], home + said[1]], "both answers, in turn, with the planet's name: %s" % [got])
	var kept: Array = m.helper.events.items().map(func(e): return e[2])
	t.check(kept == got, "and both once in the list of messages: %s" % [kept])
	s.event("from home", 0)
	s.event("for a friend", 1)
	m.sim.event("from here", 0)
	m._update_hud()
	t.check(m.hud.toast_text() == "from here", "the planet I look at speaks first: '%s'" % m.hud.toast_text())
	got = _shown(m)
	t.check(got == [home + "from home"], "then the other one, and nothing of a friend's: %s" % [got])
	s.event("covered", 0)
	m._update_hud()
	t.check(m.hud.toast_text() == home + "covered", "on the screen: '%s'" % m.hud.toast_text())
	m.sim.event("over it", 0)
	m._update_hud()
	t.check(m.hud.toast_text() == home + "covered", "news wait their turn: nothing covers it: '%s'" % m.hud.toast_text())
	got = _shown(m)
	t.check(got == ["over it"], "then the next one: %s" % [got])
	t.check(s.events.is_empty() and m.sim.events.is_empty(), "nothing is left over")

## A ship that lands on a launch pad away still has fuel for the way back. The pad's own rocket is not full, and still
## the panel must offer Load and Launch, or nobody gets home from there.
func scene_test_space_home_from_a_pad(t) -> void:
	_with_town(t, "space_pad_home/", _pad_home)

## Two settlers live on the other planet and have a launch pad, and my hero came down on it with one more. I look at it.
## -> [the pad there, the ship's id]
func _on_a_pad(t, m, pad: int, more := {}) -> Array:
	var u = m.uni
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"people": Fly._people(u, 2)}))
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, u.fleet.next_id - 1)
	var s = u.bodies[to]
	var at := PadTest._spot(s, 9, 9)
	var there := int(PadTest._add(s, "launch_pad", at.x, at.y).id)
	var want := {"hero": true, "people": Fly._people(u, 1)}
	want.merge(more)
	Fly._do(u, Commands.space_load(0, Fly._rocket(u), want))
	Fly._do(u, Commands.space_launch(0, pad, to))
	var id: int = u.fleet.next_id - 1
	Fly._arrive(u, id)
	t.check(int(u.fleet.ship(id).get("pad", 0)) == there and u.where(0) == to, "setup: he landed on the pad there: %s" % [u.fleet.ship(id)])
	m.show_body(to)
	m._process(0.016)
	m.select_building(there)
	return [there, id]

func _pad_home(t, m, _s, pad: int) -> void:
	var u = m.uni
	var g := _on_a_pad(t, m, pad)
	var id: int = g[1]
	var row = m.hud_colony.pad_row
	t.check(Pad.state(m.sim.player(0).colony.building(g[0])) != Pad.READY, "setup: the pad's own rocket is not ready")
	t.check(row.load_btn.is_visible_in_tree() and not row.load_btn.disabled, "Load can be pressed: '%s'" % row.flight_why.text)
	t.check(row.launch_btn.disabled and row.launch_btn.tooltip_text == row.flight_why.text and row.flight_why.text != "", "Launch waits and says why: '%s'" % row.flight_why.text)
	t.check(row.flight_info.text.begins_with(m.space_ui.OWN_FUEL), "it says there is fuel: '%s'" % row.flight_info.text)
	row.load_btn.pressed.emit()
	t.check(m.space_ui.load_screen.is_open(), "the loading screen opens")
	if not _press(t, m, "HeroGoes") or not _press(t, m, "LoadShip"):
		return
	u.step()
	t.check(bool(u.ship(id).hero), "my hero is aboard: %s" % [u.ship(id)])
	m.hud_colony.show_building(m.sim, g[0])
	t.check(row.launch_btn.is_visible_in_tree() and not row.launch_btn.disabled, "Launch can be pressed: '%s'" % row.flight_why.text)
	row.launch_btn.pressed.emit()
	u.step()
	t.check(int(u.ship(id).phase) == 1 and int(u.ship(id).to) == 0, "it flies home: %s" % [u.ship(id)])
	if int(u.ship(id).phase) == 1:
		Fly._arrive(u, id)
		t.check(u.where(0) == 0, "my hero is home: %d" % u.where(0))

## My second town sleeps when nobody is there to look at it. It is still mine: the button that turns the screen to it stays,
## and so does the one to the map of space.
func scene_test_space_a_sleeping_town_keeps_its_button(t) -> void:
	_with_town(t, "space_sleeper/", _sleeper)

func _sleeper(t, m, _s, pad: int) -> void:
	var u = m.uni
	var to := _settle(u, pad)
	m._process(0.016)
	m.hud_colony.panel.hide()
	m.space_ui.view.place_button(true)
	t.check(m.space_ui.view.button.visible, "setup: awake, the button is there")
	Rest.put_to_sleep(u, to)
	t.check(u.naps.has(to) and not u.bodies.has(to) and u.planets_of(0).has(to), "setup: my town there sleeps: %s" % [u.planets_of(0)])
	m.space_ui.view.place_button(true)
	t.check(m.space_ui.view.button.visible, "asleep, the button is still there")
	# (no pad at home any more and no ship: the town asleep is all he has out there)
	u.home.player(0).colony.building(pad).done = false
	u.fleet.rows.clear()
	t.check(u.ships(0).is_empty(), "setup: no ship of mine: %s" % [u.ships(0)])
	t.check(m.space_ui.has_space(), "and there is something to look at in space")
	u.home.player(0).colony.building(pad).done = true
	m.space_ui.view.button.pressed.emit()
	for i in 600:                         # (it wakes first)
		if m.sim == u.bodies.get(to):
			break
		u.step()
		m._process(0.016)
	t.check(u.bodies.has(to) and m.sim == u.bodies.get(to), "pressed, the screen shows it")

## 20 bread and 20 logs aboard, and the town has room for 15 more. I plan ten bread fewer: ten go back, and the ship holds
## what I planned. (It once took everything back first: only 15 fitted, and the ship kept a load nobody had asked for.)
func scene_test_space_fewer_goods_in_a_full_town(t) -> void:
	_with_town(t, "space_fewer/", _fewer)

func _fewer(t, m, s, pad: int) -> void:
	var u = m.uni
	var c = s.player(0).colony
	var bread: int = Defs.Res.BREAD
	var logs: int = Defs.Res.LOGS
	c.stock[Defs.Res.STONE] = 0
	for r in [bread, logs]:
		c.stock[r] = maxi(int(c.stock[r]), 40)
	Fly._do(u, Commands.space_load(0, pad, {"goods": [[bread, 20], [logs, 20]]}))
	var ls = m.space_ui.load_screen
	ls.open(u, s, m.me, pad, u.target())
	var on: Dictionary = ls.aboard()
	t.check(int(on.goods.get(bread, 0)) == 20 and int(on.goods.get(logs, 0)) == 20, "setup: 20 and 20 aboard: %s" % [on])
	c.stock[Defs.Res.STONE] += c.storage_free() - 15
	t.check(c.storage_free() == 15 and int(c.stock[Defs.Res.STONE]) >= 0, "setup: room for 15: %d" % c.storage_free())
	var had := int(c.stock[bread])
	ls._good(bread, -10)
	if not _press(t, m, "LoadShip"):
		return
	u.step()
	ls.refresh(u, s)
	u.step()
	var goods := {}                       # (the ship itself: the window may be closed by now, and then reads nothing)
	for g in ls.ship_on(u, s, 0, pad).get("goods", []):
		goods[int(g[0])] = int(goods.get(int(g[0]), 0)) + int(g[1])
	t.check(int(goods.get(bread, 0)) == 10 and int(goods.get(logs, 0)) == 20 and goods.size() == 2, "the ship holds the plan, 10 bread and 20 logs: %s" % [goods])
	t.check(int(c.stock[bread]) >= had + 5, "the bread is back in town: %d, was %d" % [int(c.stock[bread]), had])

## Windows opened at home, then my screen turns to the other planet: none stays open over it, still reading the old ground.
func scene_test_space_turning_closes_every_window(t) -> void:
	_with_town(t, "space_turn/", _turn)

func _turn(t, m, s, pad: int) -> void:
	var to := _settle(m.uni, pad)
	m._process(0.016)
	var row = m.hud_colony.ports_row
	row.lines_win = LinesPanel.new()
	row.board_win = BoardPanel.new()
	m.letters_ui = LettersUI.new()
	m.add_child(m.letters_ui)
	var write = m.letters_ui.write_dialog
	for win in [row.lines_win, row.board_win]:
		m.hud_colony.add_child(win)
		win.sim = s
		win.visible = true
	m.wp_dialog.open_new(s, 50, 90)
	write.sim = s
	write._open = true
	write.root.visible = true
	t.check(m.wp_dialog.is_open() and write.is_open(), "setup: they are open")
	m.show_body(to)
	t.check(m.sim == m.uni.bodies[to], "setup: the screen shows the other planet")
	t.check(not row.lines_win.visible and not row.board_win.visible, "the harbour's lines and its board are closed: %s %s" % [row.lines_win.visible, row.board_win.visible])
	t.check(not m.wp_dialog.is_open(), "the waypoint's window is closed")
	t.check(not write.is_open() and not write.root.visible, "the letter is closed")

## I pick a place for the next ship beside my own town there. The window says yes where the ship may land: my own land is
## no reason against it, before anything is aboard and after.
func scene_test_space_a_place_by_my_own_town(t) -> void:
	_with_town(t, "space_own_land/", _own_land)

func _own_land(t, m, _s, pad: int) -> void:
	var u = m.uni
	var to := _settle(u, pad)
	Fly._rocket(u)
	var near: Array = u.good_spots(to, 0)
	t.check(not near.is_empty() and u.landing(to, near[0].x, near[0].y) != "", "setup: a place by my town, no stranger may land there")
	if near.is_empty():
		return
	for more in [{}, {"goods": [[Defs.Res.BREAD, 5]]}]:
		if not more.is_empty():
			Fly._do(u, Commands.space_load(0, pad, more))
			t.check(not u.ships(0).is_empty(), "setup: bread aboard")
		m.space_ui.map_pad = pad
		m.space_ui.pick_place(to, 0)
		var why := String(m.space_ui.picker._check.call(near[0].x, near[0].y))
		t.check(why == "" and Flights.place_on(u.bodies[to], 0, more, near[0].x, near[0].y) == "", "aboard %s: '%s'" % [more, why])
		m.space_ui.close()

## Two settlers fly to the other planet and found my town there. My hero stays at home. -> the planet
func _settle(u, pad: int) -> int:
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"people": Fly._people(u, 2)}))
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, u.fleet.next_id - 1)
	return to

## Home storage is full when my ship lands on its pad: the goods stay aboard. The pad is filling the next rocket, and
## still the panel has the button that takes them off, once there is room.
func scene_test_space_unload_on_the_pad(t) -> void:
	_with_town(t, "space_unload/", _unload)

func _unload(t, m, _s, pad: int) -> void:
	var u = m.uni
	var bread: int = Defs.Res.BREAD
	var g := _on_a_pad(t, m, pad, {"goods": [[bread, 20]]})
	var id: int = g[1]
	var row = m.hud_colony.pad_row
	t.check(not row.unload_btn.visible, "an empty ship has nothing to unload")
	Fly._do(u, Commands.space_load(0, g[0], {"hero": true, "goods": [[bread, 20]]}), 0, int(u.target()))
	t.check(u.ship(id).goods == [[bread, 20]], "setup: 20 bread aboard: %s" % [u.ship(id)])
	var c = u.home.player(0).colony
	c.stock[Defs.Res.STONE] += c.storage_free()
	Fly._do(u, Commands.space_launch(0, g[0], 0), 0, int(u.target()))
	Fly._arrive(u, id)
	t.check(int(u.fleet.ship(id).get("pad", 0)) == pad and u.ship(id).goods == [[bread, 20]] and u.where(0) == 0, "setup: home, and the bread has no room: %s" % [u.ship(id)])
	m.show_body(0)
	m._process(0.016)
	m.select_building(pad)
	t.check(Pad.state(c.building(pad)) == Pad.FILLING and row.load_btn.disabled and row.launch_btn.disabled, "the next rocket is not full: '%s'" % row.flight_why.text)
	t.check(row.unload_btn.is_visible_in_tree() and not row.unload_btn.disabled and row.unload_btn.tooltip_text == m.space_ui.UNLOAD_TIP, "Unload all can be pressed: '%s'" % row.unload_btn.tooltip_text)
	c.stock[Defs.Res.STONE] += c.storage_free()
	row.unload_btn.pressed.emit()
	u.step()
	t.check(u.ship(id).get("goods", []) == [[bread, 20]], "no room: they stay aboard: %s" % [u.ship(id)])
	c.stock[Defs.Res.STONE] = 0
	var had: int = c.stock[bread]
	row.unload_btn.pressed.emit()
	u.step()
	t.check((u.ship(id).get("goods", []) as Array).is_empty() and c.stock[bread] > had, "room: the bread is in town, %d and %d: %s" % [had, c.stock[bread], u.ship(id)])
	m.hud_colony.show_building(m.sim, pad)
	t.check(not row.unload_btn.visible, "and the button is gone")
	# In the open, where only the ship's own card shows it: my hero steps off too, as the button says.
	Fly._do(u, Commands.space_load(0, Fly._rocket(u), {"hero": true, "people": Fly._people(u, 1)}))
	id = u.fleet.next_id - 1
	var to: int = u.target()
	# (the first good place is his own free pad there, and on it the ship would stand on the pad, not in the open)
	var open: Array = Array(u.good_spots(to, 0)).filter(func(at): return Manifest.pad_under(u.bodies[to], 0, at) == 0)
	t.check(not open.is_empty(), "setup: a place in the open")
	if open.is_empty():
		return
	var spot: Vector2i = open[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	Fly._do(u, Commands.space_load(0, -id, {"hero": true}), 0, to)
	t.check(bool(u.ship(id).hero) and int(u.ship(id).pad) < 0, "setup: aboard, in the open: %s" % [u.ship(id)])
	m.show_body(to)
	m._process(0.016)
	m.space_ui.open_ship(id)
	var b: Button = m.space_ui.card.row.unload_btn
	t.check(b.is_visible_in_tree() and not b.disabled, "the ship's card has the button")
	b.pressed.emit()
	u.step()
	t.check(not bool(u.ship(id).hero) and u.where(0) == to, "my hero is off the ship: %s" % [u.ship(id)])

## Soldiers go from town to the ship with the loading screen's own buttons, a squad at a time, fly, and stand on the other
## planet. Nobody is lost or doubled on the way.
func scene_test_space_squad_goes_along(t) -> void:
	_with_town(t, "space_squad/", _squads)

func _squad_rows(ls) -> Array:
	return ls.men_rows.filter(func(w): return w.box.is_visible_in_tree()).map(func(w): return int(w.id))

## Presses the button of this squad's row (-1 = the soldiers on the ship).
func _press_squad(t, ls, id: int) -> bool:
	for w in ls.men_rows:
		if int(w.id) == id and w.btn.is_visible_in_tree() and not w.btn.disabled:
			w.btn.pressed.emit()
			return true
	t.check(false, "the button of squad %d can be pressed: %s" % [id, _squad_rows(ls)])
	return false

## The town's own soldiers who stand in a squad of his. (Det._town also spawns 5 militia who are nobody's settlers.)
func _men(s, pid: int) -> int:
	var c = s.player(pid).colony
	if c == null or c.mil == null:
		return 0
	var n := 0
	for q in s.army.squads.n:
		if s.army.squads.is_live(q) and int(s.army.squads.faction[q]) == AD.player_faction(pid):
			for unit in s.army.squads.members[q]:
				n += int(c.mil.sol.has(unit))
	return n

## The line over the hero's button is true wherever he is, and a grey button has its reason in it.
func _hero_words(t, ls, u, s, to: int) -> void:
	var here: int = u.where(0)
	var hero = s.player(0).hero
	t.check(ls.hero_lbl.text == "Your hero stays here." and not ls.hero_btn.disabled, "he is in town: '%s'" % ls.hero_lbl.text)
	for c in [[to, 0, "Your hero is on %s." % u.body_name(to)], [-99, 0, "Your hero is on a ship."], [here, 50, "Your hero is knocked out."]]:
		u.set_where(0, c[0])
		hero.down = c[1]
		ls.refresh(u, s)
		t.check(ls.hero_lbl.text == c[2] and ls.hero_btn.disabled, "'%s' wanted, it says '%s'" % [c[2], ls.hero_lbl.text])
	u.set_where(0, here)
	hero.down = 0
	var was = s.transport                    # on a ferry of this planet: only looked at, no tick runs with it
	s.transport = Transport.new()
	s.transport.vessels[1] = {"hero": 1}
	ls.refresh(u, s)
	t.check(ls.hero_lbl.text == "Your hero is riding: get off first." and ls.hero_btn.disabled, "on a ferry it says '%s'" % ls.hero_lbl.text)
	s.transport = was
	ls.refresh(u, s)
	t.check(ls.hero_lbl.text == "Your hero stays here." and not ls.hero_btn.disabled, "and back again: '%s'" % ls.hero_lbl.text)

func _squads(t, m, s, pad: int) -> void:
	var u = m.uni
	var ls = m.space_ui.load_screen
	var to: int = u.target()
	ls.open(u, s, m.me, pad, to)
	t.check(ls.men_none.is_visible_in_tree() and ls.men_none.text == ls.NO_SOLDIERS and _squad_rows(ls).is_empty(), "no soldiers: it says how to get some")
	ls.close()
	ShipTest._grow(s, 0, 30)
	var four: int = ShipTest._squad(s, 0, 1, 4, 700, [0, 1])
	var nine: int = ShipTest._squad(s, 0, 1, 9, 700, [0, 1])
	t.check(four >= 0 and nine >= 0, "setup: squads of 4 and 9")
	if four < 0 or nine < 0:
		return
	var was: Dictionary = Fly._count(u)
	ls.open(u, s, m.me, pad, to)
	t.check(not ls.men_none.visible and _squad_rows(ls) == [four, nine], "both squads are listed: %s" % [_squad_rows(ls)])
	if not _press_squad(t, ls, four):
		return
	var w: Dictionary = ls.men_rows[1]
	t.check(w.lbl.text == "Squad %d: 9 soldiers" % (nine + 1) and ls.men_lbl.text == "4 of 12", "seats: '%s' / '%s'" % [w.lbl.text, ls.men_lbl.text])
	t.check(w.btn.disabled and w.why.is_visible_in_tree() and w.why.text == ls.Manifest.E_SOLDIERS % 12, "13 are too many, said at the row: '%s'" % w.why.text)
	t.check(Census.diff(was, Fly._count(u)).is_empty(), "nothing moved yet")
	_hero_words(t, ls, u, s, to)
	if not _press(t, m, "HeroGoes") or not _press(t, m, "CrewPlus") or not _press(t, m, "CrewPlus") or not _press(t, m, "LoadShip"):
		return
	u.step()
	var id: int = u.fleet.next_id - 1
	t.check(int(u.ship(id).get("soldiers", 0)) == 4 and int(u.ship(id).people) == 2 and _men(s, 0) == 9, "4 soldiers and 2 settlers aboard, 9 in town: %d in town, %s" % [_men(s, 0), u.ship(id)])
	# One settler less: the ship is emptied and filled again, and the soldiers who stay aboard are still going.
	ls.open(u, s, m.me, pad, to)
	t.check(_squad_rows(ls) == [-1, nine] and ls.men_lbl.text == "4 of 12", "they are listed as on the ship: %s" % [_squad_rows(ls)])
	if not _press(t, m, "CrewMinus") or not _press(t, m, "LoadShip"):
		return
	u.step()
	ls.refresh(u, s)
	u.step()
	id = int(u.ships(0)[0].id) if not u.ships(0).is_empty() else 0
	t.check(not ls.is_open() and int(u.ship(id).get("soldiers", 0)) == 4 and int(u.ship(id).people) == 1 and bool(u.ship(id).hero), "one settler less, the same soldiers: %s" % [u.ship(id)])
	was = Fly._count(u)
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	t.check(u.bodies.has(to) and u.bodies[to].army != null and _men(u.bodies[to], 0) == 4, "4 soldiers stand on the other planet")
	var now: Dictionary = Fly._count(u)
	t.check(now.get("people", 0) == was.get("people", -1) and now.get("units", 0) == was.get("units", -1), "nobody lost or doubled: %s, then %s" % [was, now])

## The panel of a pad with a loaded ship reaches down to the row of my squads: no squad button lies over it.
func scene_test_space_squads_beside_the_pad(t) -> void:
	_with_town(t, "space_squad_strip/", _strip)

func _strip_over(m) -> Array:
	m.squad_chips.refresh()
	ClicksRig._sort(m)
	var card: Rect2 = m.hud_colony.panel.get_global_rect()
	return m.squad_chips.strip_rects().filter(func(r: Rect2): return r.intersects(card))

func _strip(t, m, s, pad: int) -> void:
	var u = m.uni
	ShipTest._grow(s, 0, 30)
	for i in 4:
		t.check(ShipTest._squad(s, 0, 1, 4, 700, [0, 1]) >= 0, "setup: squad %d" % (i + 1))
	Fly._do(u, Commands.space_load(0, pad, {"people": Fly._people(u, 2)}))   # my hero stays: the strip sits over his bars
	m.select_building(pad)
	ClicksRig.settle(m)
	var chips = m.squad_chips
	var panel: Control = m.hud_colony.panel
	t.check(panel.is_visible_in_tree() and m.hud_colony.pad_row.unload_btn.is_visible_in_tree(), "setup: the loaded pad's panel is open")
	chips.beside.erase(panel)
	t.check(not _strip_over(m).is_empty(), "setup: they would meet: %s and %s" % [panel.get_global_rect(), chips.strip_rects()])
	chips.beside.append(panel)
	var over := _strip_over(m)
	t.check(over.is_empty() and chips.strip_rects().size() >= 4, "all squads show and none is over the panel: %s over %s" % [over, panel.get_global_rect()])

## The longest panel of a pad (a ship on it, nobody works, no power) ends above the pack bar, and scrolls to its last line.
## 1280 wide it is narrow enough to stand beside the bottom cluster (ui/colony_hud.gd _place_panel, the 181 art px card of
## e3c973e8b); 1024 wide there is no room beside it, and only the middle part's scrolling keeps it off the pack bar.
func scene_test_space_pad_panel_off_the_pack_bar(t) -> void:
	_with_town(t, "space_pad_panel/", _pad_panel)

func _pad_panel(t, m, _s, pad: int) -> void:
	_on_a_pad(t, m, pad)
	Rig.light(m.sim, false)
	for i in 40:
		m.uni.step()                      # the pad knows it has no power and no workers
	var hc = m.hud_colony
	var sizes: Array[Vector2i] = [Vector2i(960, 540)]
	for i in 9:
		sizes.append(Vector2i(1280, 720 + 40 * i))
		sizes.append(Vector2i(1024, 720 + 40 * i))
	var tight := 0                        # windows where the panel fits on the screen, but only over the pack bar
	var seen: Array = []
	for vp in sizes:
		(m.get_viewport() as SubViewport).size = vp
		_look(m)
		var panel: Rect2 = hc.panel.get_global_rect()
		var pack: Rect2 = hc.pack_box.get_global_rect()
		t.check(hc.panel.is_visible_in_tree() and hc.pad_row.route_btn.is_visible_in_tree() and hc.pack_box.is_visible_in_tree(), "%s setup: the pad's panel and the pack bar show" % vp)
		t.check(not panel.intersects(pack) and not panel.intersects(hc._hotbar_rect()), "%s: the panel %s lies on the pack bar %s" % [vp, panel, pack])
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(panel) and panel.encloses(hc._hint.get_global_rect()), "%s: all of it on the screen: %s" % [vp, panel])
		var full: float = hc._mid.get_combined_minimum_size().y
		var whole: float = panel.end.y - hc._mid_box.size.y + full
		if vp == Vector2i(1024, 720):
			t.check(whole > pack.position.y and panel.end.x > pack.position.x and panel.position.x < pack.end.x, "setup: all of it would reach the pack bar %s: down to %d: '%s'" % [pack, int(whole), hc._info.text])
		if vp == Vector2i(1280, 720):
			t.check(whole > pack.position.y and panel.position.x >= pack.end.x, "%s: all of it would reach down to the pack bar %s, so it stands beside it: %s" % [vp, pack, panel])
		t.check(hc._mid_box.size.y >= full - 0.5 or (hc._mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
			and hc._mid_box.get_v_scroll_bar().max_value >= full - 0.5), "%s: the middle %s scrolls to its last line (%d)" % [vp, hc._mid_box.size, int(full)])
		# As short as it gets with only its details scrolled, as ui/colony_hud.gd _fit_info() counts it.
		var low: float = panel.position.y + hc.panel.get_combined_minimum_size().y - hc._mid_box.get_combined_minimum_size().y + full \
			- hc._info_box.get_combined_minimum_size().y + minf(hc._info.get_combined_minimum_size().y, GameTheme.px(hc.INFO_MIN))
		var gap := GameTheme.px(2)
		seen.append([vp, int(low), int(pack.position.y)])
		if low > pack.position.y and low <= vp.y - gap and panel.position.x < pack.end.x:
			tight += 1
		_look(m)
		t.check(hc.panel.get_global_rect() == panel, "%s: it stays where it is: %s, then %s" % [vp, panel, hc.panel.get_global_rect()])
	t.check(tight > 0, "setup: a window where only the middle part's scrolling keeps it off the pack bar: %s" % [seen])

## Main hands the panel to the strip.
func scene_test_space_strip_knows_the_panel(t) -> void:
	_with_town(t, "space_strip_main/", func(t2, m, _s, _pad): t2.check(m.squad_chips.beside.has(m.hud_colony.panel), "the strip keeps clear of the building panel"))

const TOWN_NEWS := "Population 50: the colony is growing"

## News never lies over an open space screen: it is read once the screen is closed. The answer to a press shows at once.
func scene_test_space_news_waits_for_the_screen(t) -> void:
	_with_town(t, "space_news_waits/", _news_waits)

func _news_waits(t, m, s, pad: int) -> void:
	var hud = m.hud
	var ls = m.space_ui.load_screen
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(960, 540)]:
		(m.get_viewport() as SubViewport).size = vp
		_shown(m)
		ls.open(m.uni, s, m.me, pad, m.uni.target())
		hud.news(TOWN_NEWS)
		_look(m)
		var panel: Rect2 = ls.panel.get_global_rect()
		var box: Control = hud.toast_box
		t.check(ls.is_open() and hud.open_screen_rects().has(panel), "%s: the news knows the open screen %s: %s" % [vp, panel, hud.open_screen_rects()])
		t.check(hud.toast_text() == TOWN_NEWS or hud.news_waiting().has(TOWN_NEWS), "%s: it waits: '%s', %s" % [vp, hud.toast_text(), hud.news_waiting()])
		t.check(not box.visible or not box.get_global_rect().intersects(panel), "%s: '%s' %s lies over the screen %s" % [vp, hud.toast_text(), box.get_global_rect(), panel])
		hud.toast("Not enough food.")
		ClicksRig.settle(m)
		t.check(box.visible and hud.toast_text() == "Not enough food.", "%s: an answer shows at once: '%s'" % [vp, hud.toast_text()])
		ls.close()
		t.check(_shown(m).has(TOWN_NEWS), "%s: the news comes after it" % vp)
		hud.news(TOWN_NEWS)
		ClicksRig.settle(m)
		t.check(box.visible, "%s: and is seen" % vp)

## A hint card on the screen makes room for the red line in the same look at the town that brings the line up.
func scene_test_space_hint_off_the_red_line(t) -> void:
	_with_town(t, "space_hint_line/", _hint_line)

func _hint_line(t, m, s, _pad: int) -> void:
	for food in [false, true]:
		_hint_at_sizes(t, m, s, food)

## `food`: the line is "No food left", else the full store's. The town is no sandbox (its goods are topped up, its store
## never fills) and starts each size with a little of everything.
func _hint_at_sizes(t, m, s, food: bool) -> void:
	var c = s.player(0).colony
	var sh = m.hud_survival
	var met := 0
	var seen: Array = []
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(960, 540), Vector2i(1920, 1080), Vector2i(568, 320), Vector2i(393, 852), Vector2i(320, 568)]:
		(m.get_viewport() as SubViewport).size = vp
		c.sandbox = false
		for r in Defs.RES_COUNT:
			c.stock[r] = 5
		_shown(m)
		m.hud.notice(SpaceUi.HINTS["space_load"][0], SpaceUi.HINTS["space_load"][1], Color(0, 0, 0, 0), 60000)
		_look(m)
		var box: Control = m.hud.notice_box
		var up: bool = box.visible
		t.check(not sh.banner.visible, "%s: setup: no red line yet: '%s', room %d" % [vp, sh.banner_label.text, sh.goods_room(c)])
		t.check(up or vp.x < 400, "%s: setup: the card is up" % vp)      # an upright phone may have no room for it
		var was: Rect2 = box.get_global_rect()
		if food:
			for r in Defs.FOOD_EAT_ORDER:
				c.stock[r] = 0
			m._update_hud()
			t.check(not sh.banner.visible and sh.short_good(c) == Defs.Res.FOOD, "%s: setup: the food is just gone" % vp)
			sh._short_from = s.tick - sh.SHORT_HOLD_TICKS      # and now for 5 seconds
		else:
			c.stock[Defs.Res.LOGS] += 215000
		m._update_hud()
		var line: Rect2 = sh.banner_rect()
		var now: Rect2 = box.get_global_rect()
		seen.append([vp, up, was, line, box.visible, now])
		met += 1 if up and was.intersects(line) else 0
		t.check(line.has_area() and sh.banner_label.text.begins_with("No food left" if food else "STORAGE FULL"), "%s: the line is up: %s '%s'" % [vp, line, sh.banner_label.text])
		t.check(box.visible or vp.y < 400 or vp.x < 400, "%s: and the card" % vp)       # a phone may have no room for both: the line stays
		t.check(not box.visible or not now.intersects(line), "%s: the card %s lies over the red line %s" % [vp, now, line])
	print("SAY hint and red line (food %s): %s" % [food, seen])
	t.check(met > 0, "setup: a window where the line comes up under the card: %s" % [seen])

## The red storage box beside the open pad panel, with and without the loading screen before it: as tall as its lines and
## its button, no more and no less.
func scene_test_space_storage_box_is_as_tall_as_its_words(t) -> void:
	_with_town(t, "space_storage_box/", _box)

func _box(t, m, s, pad: int) -> void:
	var hs = m.hud_survival
	var ls = m.space_ui.load_screen
	s.player(0).colony.sandbox = false    # a sandbox's storage never fills
	s.player(0).colony.stock[Defs.Res.LOGS] += 215000
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(960, 540)]:
		(m.get_viewport() as SubViewport).size = vp
		_shown(m)
		m.select_building(pad)
		for open in [false, true]:
			if open:
				ls.open(m.uni, s, m.me, pad, m.uni.target())
			_look(m)
			var lab: Label = hs.banner_label
			var lines: int = lab.get_line_count()
			var words: float = lines * lab.get_line_height() + (lines - 1) * lab.get_theme_constant(&"line_spacing")
			var rest: float = hs.banner_button.get_combined_minimum_size().y + hs._bcol.get_theme_constant(&"separation") \
				+ hs.banner.get_theme_stylebox(&"panel").get_minimum_size().y
			var box: Rect2 = hs.banner_rect()
			print("SAY storage box %s, loading screen %s: %s, %d lines: %s + %s, panel %s" % [vp, open, box, lines, words, rest, m.hud_colony.panel.get_global_rect()])
			t.check(ls.is_open() == open and box.has_area() and m.hud_colony.panel.is_visible_in_tree(), "%s: setup: the box is up beside the panel" % vp)
			t.check(absf(box.size.y - words - rest) <= GameTheme.px(2), "%s, loading screen %s: the box is %s tall, its %d lines and button need %s" % [vp, open, box.size.y, lines, words + rest])
		ls.close()
		m.deselect()

## Each next step is said once ever: a launch pad after Rocketry, then the right click on the ship I stand beside.
func scene_test_space_hints_once(t) -> void:
	_with_town(t, "space_hints/", _hints)

func _hints(t, m, s, pad: int) -> void:
	var u = m.uni
	var ui = m.space_ui
	var c = s.player(0).colony
	var file: String = ProjectSettings.globalize_path(m.prefs.path)
	DirAccess.remove_absolute(file)
	ui._hinted.clear()
	m.hud.notice_text = ""
	ui.refresh()
	t.check(m.hud.notice_text == "", "a launch pad stands: nothing to say: '%s'" % m.hud.notice_text)
	var b: Dictionary = c.building(pad)
	b.kind = "house"
	c.tech.done.erase("space_flight")
	c.tech.done.erase("rocketry")
	t.check(c.tech.has("rocketry"), "setup: a sandbox")
	ui.refresh()
	t.check(m.hud.notice_text == "", "a sandbox never learned it: '%s'" % m.hud.notice_text)
	c.tech.done["rocketry"] = true
	m.selected_id = pad
	ui.refresh()
	t.check(m.hud.notice_text == "", "it waits while a panel is open: '%s'" % m.hud.notice_text)
	m.selected_id = 0
	ui.refresh()
	var said: String = m.hud.notice_text
	t.check(said.contains("build a launch pad") and said.contains("needs Space flight"), "after Rocketry: '%s'" % said)
	m.hud.notice_text = ""
	ui.refresh()
	ui._hinted.clear()                    # the next start of the game
	ui.refresh()
	t.check(m.hud.notice_text == "", "it came again: '%s'" % m.hud.notice_text)
	t.check(m.hud._notice_until > 0, "setup: the card is still up")
	b.kind = Pad.KIND
	ui.refresh()
	t.check(m.hud._notice_until == 0 and not m.hud.notice_box.visible, "a launch pad stands: the card goes")
	c.tech.done["space_flight"] = true
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"hero": true, "people": Fly._people(u, 2)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	for i in 100:
		m._process(0.1)
		if m.hud.notice_text != "":
			break
	t.check(m.hud.notice_text.ends_with(SpaceUi.HINTS["space_load"][1]), "beside my ship: '%s'" % m.hud.notice_text)
	m.hud.notice_text = ""
	ui._hinted.clear()
	ui.refresh()
	t.check(m.hud.notice_text == "", "it came again: '%s'" % m.hud.notice_text)
	DirAccess.remove_absolute(file)

## A refusal says what is wrong and then what to do about it.
func test_space_refusals_say_what_to_do(t) -> void:
	for why: String in [Flights.E_STORE, Manifest.E_EMPTY, Manifest.E_POP, Manifest.E_HERO]:
		t.check(why.count(". ") >= 1 and why.ends_with("."), "it says what to do: '%s'" % why)
	var g := Fly._game()
	var u = g[0]
	t.check(u.can_order(0, g[2], "set_difficulty").ends_with("Go there to do it."), "an order nobody gives from afar: '%s'" % u.can_order(0, g[2], "set_difficulty"))
	Fly._do(u, Commands.space_load(0, g[1], {"hero": true, "people": Fly._people(u, 2)}))
	Fly._do(u, Commands.space_launch(0, g[1], g[2]))
	t.check(u.where(0) < 0 and u.can_order(0, 0, "move").contains("on a ship. You can do that again"), "he flies: '%s'" % u.can_order(0, 0, "move"))

## A ship on its way can still be given another place, with the travel map's own button.
func scene_test_space_change_place(t) -> void:
	Bake.reset()                          # the test before this one may still be painting the other planet
	_with_town(t, "space_place/", _change)

func _change(t, m, _s, pad: int) -> void:
	var u = m.uni
	var ui = m.space_ui
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"people": Fly._people(u, 2)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	t.check(int(u.ship(id).phase) == 1 and u.ship(id).at == spot, "setup: on its way: %s" % [u.ship(id)])
	Bake.recipes()
	for i in 200:
		if not m.chunks.bake_pending():
			break
		Bake.wait_tasks()
		m._process(0.016)
	t.check(m.chunks.async_bake and not m.chunks.bake_pending(), "setup: the planet on the screen is painted")
	t.check(Bake.painted(Bake.plan_for(ui.ground_of(to))) == null, "setup: the other planet is not painted yet")
	var home = Bake.current()
	ui.open_map()
	ui.refresh()
	var b := ui.space_map.root.find_child("ShipDo1", true, false) as Button
	t.check(b != null and b.is_visible_in_tree() and b.text == "Change place", "the button: '%s'" % ("none" if b == null else b.text))
	if b == null:
		return
	b.pressed.emit()
	var pk = ui.picker
	t.check(pk.is_open(), "the places are shown")
	for i in 3000:
		if not pk.looking():
			break
		pk._process(0.016)
	t.check(pk.spot == spot, "the place he has now is picked: %s and %s" % [pk.spot, spot])
	Bake.wait_tasks()
	t.check(Bake.painted(pk._look) != null and is_same(Bake.current(), home), "the planet in the window is painted ahead, the screen keeps its own")
	var other := -1
	for i in pk.spots.size():
		if pk.spots[i] != spot:
			other = i
			break
	t.check(other >= 0, "setup: a second place: %s" % [pk.spots])
	if other < 0:
		return
	var want: Vector2i = pk.spots[other]
	pk._rows[other].pressed.emit()
	t.check(not pk.ok_btn.disabled, "it can be chosen: '%s'" % pk.line_lbl.text)
	pk.ok_btn.pressed.emit()
	u.step()
	t.check(u.ship(id).at == want and int(u.ship(id).phase) == 1, "the ship lands there now: %s, not %s" % [want, u.ship(id)])
	Fly._arrive(u, id)
	t.check(u.bodies.has(to) and not u.bodies[to].player(0).colony.buildings.is_empty(), "and it landed")

## A click on the title of the ship's card opens the name window, and Save gives the ship its name.
func scene_test_space_rename_ship(t) -> void:
	_with_town(t, "space_name/", _rename)

func _rename(t, m, _s, pad: int) -> void:
	var u = m.uni
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"hero": true, "people": Fly._people(u, 2)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	m._process(0.016)
	m.space_ui.open_ship(id)
	var card = m.space_ui.card
	var was: String = u.ship(id).name
	t.check(card.title.is_visible_in_tree() and card.title.text == was and card.title.mouse_filter == Control.MOUSE_FILTER_STOP, "the title: '%s'" % card.title.text)
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	t.check(card.title.tooltip_text == card.RENAME_TIP, "setup: the title says what a click does: '%s'" % card.title.tooltip_text)
	card.title.gui_input.emit(e)
	var w = m.wp_dialog
	t.check(card.title.tooltip_text == "", "no tip comes up over the open window: '%s'" % card.title.tooltip_text)
	t.check(w.is_open() and w.edit.text == was and w.edit.max_length == Flights.NAME_MAX, "the window has its name: '%s'" % w.edit.text)
	t.check(not w.info.is_visible_in_tree() and not w.swatches[0].is_visible_in_tree() and not w.xy_row.is_visible_in_tree() and not w.delete_btn.is_visible_in_tree(), "and nothing of a waypoint")
	var marks: int = m.sim.explore.waypoints.size()
	w.edit.text = "Star Hopper"
	w.save_btn.pressed.emit()
	u.step()
	t.check(not w.is_open() and u.ship(id).name == "Star Hopper" and m.sim.explore.waypoints.size() == marks, "named: '%s'" % u.ship(id).name)
	m.space_ui.refresh()
	t.check(card.title.tooltip_text == card.RENAME_TIP, "the window is closed, the title has its tip again: '%s'" % card.title.tooltip_text)
	t.check(card.title.text == "Star Hopper", "the card says so: '%s'" % card.title.text)
	w.open_new(m.sim, 5, 5)
	t.check(w.swatches[0].is_visible_in_tree() and w.info.is_visible_in_tree() and w.edit.max_length == w.Explore.WP_NAME_MAX, "a waypoint still has its colours")
	w.close()

## Lane space-test (B3): a rocket stands ready: Load, Where to and Launch show without scrolling, in a small window too.
func scene_test_space_pad_buttons_without_scrolling(t) -> void:
	_with_town(t, "space_pad_buttons/", _pad_buttons)

func _pad_buttons(t, m, _s, pad: int) -> void:
	m.select_building(pad)
	m._process(0.016)
	var hc = m.hud_colony
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(320, 568)]:
		(m.get_viewport() as SubViewport).size = vp
		_look_sized(m)
		hc._mid_box.scroll_vertical = 0
		_look(m)
		var seen: Rect2 = hc._mid_box.get_global_rect().intersection(Rect2(Vector2.ZERO, Vector2(vp)))
		for b: Button in [hc.pad_row.load_btn, hc.pad_row.where_btn, hc.pad_row.launch_btn]:
			t.check(b.is_visible_in_tree() and seen.grow(0.5).encloses(b.get_global_rect()), "%s: '%s' %s shows in %s without scrolling" % [vp, b.text, b.get_global_rect(), seen])

## Lane space-test-5: a rocket is being built and the crew sleeps, the longest panel. Its lower edge cuts no button in two.
func scene_test_space_pad_no_button_cut(t) -> void:
	_with_town(t, "space_pad_cut/", _no_button_cut)

func _no_button_cut(t, m, s, pad: int) -> void:
	var b: Dictionary = s.colony.building(pad)
	s.colony.set_workers(pad, 4)
	b["rk"] = {"s": 1, "n": 5}
	b["pw"] = 1
	s.paused = true                            # a game step in between would wake the crew and count the (missing) power plants
	var crew: Array = s.colony.agents.filter(func(a): return int(a.b) == pad)
	t.check(not crew.is_empty(), "setup: the pad has a crew")
	for a in crew:
		a["task"] = {"k": "shelter", "s": "go"}
	m.select_building(pad)
	m._process(0.016)
	var hc = m.hud_colony
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(320, 568)]:
		(m.get_viewport() as SubViewport).size = vp
		_look_sized(m)
		hc._mid_box.scroll_vertical = 0
		_look(m)
		t.check(hc.pad_row.why.text.begins_with("The crew is asleep"), "setup: %s: '%s'" % [vp, hc.pad_row.why.text])
		var box: Rect2 = hc._mid_box.get_global_rect()
		var n := 0
		for c: Control in hc._mid.find_children("*", "BaseButton", true, false):
			if not c.is_visible_in_tree():
				continue
			n += 1
			var r := c.get_global_rect()
			var whole: bool = r.end.y <= box.end.y + 0.5
			var below: bool = r.position.y >= box.end.y - 0.5
			t.check(whole or below, "%s: '%s' (%s) is whole or below the edge at %d" % [vp, c.get("text"), r, int(box.end.y)])
		t.check(n > 0 and box.size.y >= GameTheme.px(hc.MID_MIN), "%s: %d buttons, the part is %d high" % [vp, n, int(box.size.y)])
		print("space pad: %s: the middle part is %d high, its details %d, %d buttons" % [vp, int(box.size.y), int(hc._mid.size.y), n])

## At night the whole crew sleeps: the panel says why the rocket stands still, and by day it says nothing.
func scene_test_space_pad_crew_asleep(t) -> void:
	var s = PadTest._town(4)
	var b: Dictionary = PadTest._pad(s)
	for e in PadTest.WHOLE:
		s.colony.stock[int(e[0])] = 100
	t.check(Pad.order(s.colony, int(b.id), true) == "", "setup: a rocket is ordered")
	var hud = load("res://ui/colony_hud.gd").new()
	t.root.add_child(hud)
	Rig.light(s, false)
	for i in 60:
		s.step()
	hud.show_building(s, int(b.id))
	t.check(Pad.why(s, b) == "" and hud.pad_row.why.text == "", "by day nothing is wrong: '%s'" % hud.pad_row.why.text)
	Rig.light(s, true)
	var said := ""
	for i in 3000:
		s.step()
		if i % 30 == 0:
			hud.show_building(s, int(b.id))
			said = hud.pad_row.why.text
			if said != "":
				break
	t.check(Pad.busy(b) and Pad.why(s, b) == "" and said == "The crew is asleep. Work goes on in the morning.", "at night: '%s'" % said)
	Rig.light(s, false)
	for i in 60:
		s.step()
	hud.show_building(s, int(b.id))
	t.check(hud.pad_row.why.text == "", "in the morning it is gone: '%s'" % hud.pad_row.why.text)
	hud.queue_free()
