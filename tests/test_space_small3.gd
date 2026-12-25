extends RefCounted
## Lane space-small-3: four small faults of the screens, each through the real main in a window of that size.
## Every test was red on the old code: tools/qa/cloud_space_small3_red.sh.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const UL = preload("res://tests/test_ui_left.gd")
const Town = preload("res://tests/test_space_orders_ui.gd")
const Clicks = preload("res://tests/clicks_rig.gd")
const Fly = preload("res://tests/test_space_flights.gd")
const MP = preload("res://tests/test_mp_ui.gd")
const Commands = preload("res://sim/commands.gd")
const LettersButton = preload("res://ui/letters/letters_button.gd")
const SpaceUi = preload("res://game/space_ui.gd")

const SIZES := [Vector2i(1920, 1080), Vector2i(1280, 720), Vector2i(568, 320), Vector2i(393, 852), Vector2i(320, 568)]

static func _resize(m, vp: Vector2i) -> void:
	(m.get_viewport() as SubViewport).size = vp
	_frames(m)

## The badges are placed by main's own frame, the cards by the panels' writes: each sees the other after a round or two.
static func _frames(m) -> void:
	for i in 3:
		Town._look(m)
		m._process(0.016)

## A shared world: Letters and the players badge hang under the speed line.
static func _shared(m) -> void:
	var s = MP.FakeSession.new()
	s.list = [MP._p(0, "Kai", "", true, true, true), MP._p(1, "Mia", "", true), MP._p(2, "Leo", "", true), MP._p(3, "Sam", "", false)]
	m.hud.bind_session(s)
	m.hud.set_letters_button(LettersButton.new())
	m.hud.letters_button.visible = true

static func _alone(m) -> void:
	m.hud.bind_session(null)
	MP._done()

# --- 1: the badges and the cards of the right column ------------------------------------------------------------------

func scene_test_small3_badges_off_the_cards(t) -> void:
	Town.new()._with_town(t, "small3_badges/", _badges)

func _badges(t, m, _s, pad: int) -> void:
	var u = m.uni
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"hero": true, "people": Fly._people(u, 4)}))
	var id: int = u.fleet.next_id - 1
	_shared(m)
	for vp: Vector2i in SIZES:
		m.select_building(pad)
		_resize(m, vp)
		t.check(m.hud_colony.panel.is_visible_in_tree(), "%s: setup: the pad's panel is open" % vp)
		_clear(t, m, vp, "the pad", m.hud_colony.panel)
		m.select_building(-1)
		_resize(m, vp)
		t.check(not m.hud_colony.panel.is_visible_in_tree(), "%s: setup: the pad's panel is shut" % vp)
		_clear(t, m, vp, "shut", null)
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	m._process(0.016)
	var card = m.space_ui.card
	for vp: Vector2i in SIZES:
		m.space_ui.open_ship(id)
		_resize(m, vp)
		Town.Screens._layout(card)              # a frame measures the wrapped place line again at its width; here the card stayed 1002 px tall
		_frames(m)
		t.check(card.is_visible_in_tree(), "%s: setup: the ship's card is up" % vp)
		_clear(t, m, vp, "the ship", card)
		Clicks.click_at(m.get_viewport(), card.close_btn.get_global_rect().get_center())
		t.check(not card.is_visible_in_tree(), "%s: a click on the ship's X closes its card" % vp)
	# The same scale, the same words, a narrower window: nothing else tells the badges to move.
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		(m.get_viewport() as SubViewport).size = vp
		m._hud_timer = 99.0                    # the very next frame, not the beat four times a second
		m._process(0.016)
		var edge: float = m.hud.players_chip.get_global_rect().end.x
		t.check(absf(edge - (vp.x - 4.0 * GameTheme.ui_scale)) < 1.0, "%s: the badges come along in the next frame: right edge %s" % [vp, edge])
		m._hud_timer = 0.0
		_resize(m, vp)
		_clear(t, m, vp, "narrower", null)
	_alone(m)

## All that has a place of its own on the screen, by name.
static func _others(m) -> Dictionary:
	var out := {"the resource box": m.hud_colony.top_rect(), "the clock card": m.hud_survival.card_rect(), "the menu bar": m.hud_colony.menu_bar_rect(),
		"the goals": m.hud._goal_cards_rect(), "PAUSED / Zoom": m.hud.status_label.get_global_rect(),
		"the red line": m.hud_survival.banner_rect()}
	if m.minimap is Control and m.minimap.is_visible_in_tree():
		out["the small map"] = m.minimap.get_global_rect()
	var i := 0
	for low: Rect2 in m.hud_colony.bottom_rects():
		out["the bottom row %d" % i] = low
		i += 1
	return out

## The badges are up, on the screen, off the open card (null = none) and off every other card, and they stay there.
func _clear(t, m, vp: Vector2i, what: String, card: Control) -> void:
	var others := _others(m)
	# Their own place too, not only where a second look puts them: the cards of the right column and the red line go by it.
	var own: Rect2 = m.hud_colony.chip_rect()
	for name: String in ["the resource box", "the clock card"]:
		t.check(own.has_area() and not own.intersects(others[name]), "%s, %s: the badges' own place %s is off %s %s" % [vp, what, own, name, others[name]])
	t.check(others["the resource box"].has_area() and others["the clock card"].has_area(), "%s, %s: setup: the cards are up: %s" % [vp, what, others])
	for b: Control in [m.hud.letters_button, m.hud.players_chip]:
		var at: Rect2 = b.get_global_rect()
		for name: String in others:
			t.check(not at.intersects(others[name]), "%s, %s: %s %s is off %s %s" % [vp, what, b.name, at, name, others[name]])
		_frames(m)
		t.check(b.get_global_rect() == at, "%s, %s: %s stays at %s: %s" % [vp, what, b.name, at, b.get_global_rect()])
	if vp != Vector2i(568, 320):                 # (too low for a column: there they stand where there is room)
		var right: float = m.hud.players_chip.get_global_rect().end.x
		t.check(absf(right - (vp.x - 4.0 * GameTheme.ui_scale)) < 1.0, "%s, %s: the badges hang in the right column, a card starts under them: right edge %s" % [vp, what, right])
	var r: Rect2 = card.get_global_rect() if card != null else Rect2()
	for b: Control in [m.hud.letters_button, m.hud.players_chip, m.hud.status_label]:
		var br: Rect2 = b.get_global_rect()
		print("SAY small3 badges %s %s: %s %s, card %s" % [vp, what, b.name, br, r])
		t.check(b.is_visible_in_tree() and UL._inside(br, vp), "%s, %s: setup: %s is on the screen: %s" % [vp, what, b.name, br])
		t.check(not br.intersects(r), "%s, %s: %s %s is off the card %s" % [vp, what, b.name, br, r])
	t.check(card == null or UL._inside(r, vp), "%s, %s: the card %s is on the screen" % [vp, what, r])

## The red line comes up: badges and goals are off it in the same frame, not at the next one or a quarter second later.
func scene_test_small3_badges_off_the_red_line(t) -> void:
	Town.new()._with_town(t, "small3_line/", _red_line)

func _red_line(t, m, _s, pad: int) -> void:
	var u = m.uni
	var to: int = u.target()
	Fly._do(u, Commands.space_load(0, pad, {"hero": true, "people": Fly._people(u, 4)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	m._process(0.016)
	var s = m.sim
	var sh = m.hud_survival
	var c = s.player(0).colony
	c.sandbox = false
	for r in Defs.FOOD_EAT_ORDER:
		c.stock[r] = 0
	_shared(m)
	# The game hangs the goals in at the first look for news, on a timer; a town of a test has none yet.
	var gc = m.get_node_or_null(^"GoalCards")
	if gc == null:
		gc = load("res://ui/goal_cards.gd").attach(m)
	var met := {}                                # what stood where the line comes: else the test proves nothing
	for vp: Vector2i in SIZES:
		for open in [true, false]:                 # the ship's card
			if open:
				m.space_ui.open_ship(id)
			_resize(m, vp)
			Town.Screens._layout(m.space_ui.card)
			if not open and m.space_ui.card.is_visible_in_tree():
				Clicks.click_at(m.get_viewport(), m.space_ui.card.close_btn.get_global_rect().get_center())
			t.check(m.space_ui.card.is_visible_in_tree() == open, "%s: setup: the ship's card is %s" % [vp, "up" if open else "shut"])
			for sc in gc.root.find_children("ThemeScaler", "", true, false):
				sc._check()
			sh.close_help()
			m.hud.you_card = false                    # "You are Kai" comes before the goals; this is some minutes later
			sh._short_from = s.tick
			_frames(m)
			t.check(sh.short_good(c) == Defs.Res.FOOD, "%s: setup: an empty store: food %d, people %d" % [vp, c.food_stored(), c.agents.size()])
			for i in 2:
				gc.refresh()
				Town.Screens._layout(gc.root)
				_frames(m)
			t.check(not sh.banner_rect().has_area(), "%s, card %s: setup: no red line yet" % [vp, open])
			var was := _by_line(m)
			print("SAY small3 goals %s card %s: '%s' %s, hidden %s, modal %s, playing %s, room %s" % [vp, open, gc.shown, gc.placed, gc._hidden_now(), m._modal(), m.playing, gc.wait_btn.get_combined_minimum_size()])
			sh._short_from = s.tick - sh.SHORT_HOLD_TICKS
			m._hud_timer = 0.0
			m._process(0.016)
			gc._t = 0.0
			gc._process(0.016)
			var line: Rect2 = sh.banner_rect()
			var now := _by_line(m)
			print("SAY small3 red line %s card %s: %s, was %s, now %s" % [vp, open, line, was, now])
			t.check(line.has_area(), "%s, card %s: the red line is up" % [vp, open])
			for name: String in now:
				if was[name].intersects(line):
					met[name] = true
				t.check(not now[name].intersects(line), "%s, card %s: %s %s is off the red line %s in its first frame" % [vp, open, name, now[name], line])
	t.check(met.has("the goals") and met.has("the players badge"), "setup: they stood where the line comes, somewhere: %s" % [met])
	_alone(m)

static func _by_line(m) -> Dictionary:
	return {"the goals": m.hud._goal_cards_rect(), "Letters": m.hud.letters_button.get_global_rect(), "the players badge": m.hud.players_chip.get_global_rect()}

# --- 2: the pressed button's own tooltip over the question ------------------------------------------------------------

## A tooltip as the viewport makes it: a PopupPanel of the theme's own kind, under the button it belongs to.
func scene_test_small3_question_drops_the_tooltip(t) -> void:
	var keep: int = GameTheme.ui_scale
	var sv := SubViewport.new()
	sv.size = Vector2i(393, 852)
	sv.gui_embed_subwindows = true
	t.root.add_child(sv)
	var c = load("res://ui/mp_confirm.gd").new()
	sv.add_child(c)
	var btn := Button.new()
	sv.add_child(btn)
	var tip := _tip(btn, &"TooltipPanel")
	var menu := _tip(btn, &"")
	t.check(tip.visible and menu.visible, "setup: a tooltip and another popup are up")
	c.ask("Go up?", "Mia stays on the planet.", "Go up", "Not now", Callable(), Callable())
	t.check(c.is_open(), "the question is open")
	t.check(not tip.visible, "the tooltip of the pressed button is gone")
	t.check(menu.visible, "another popup is left alone")
	# A move of the pointer after the press makes the tooltip anew, a second into the question.
	var late := _tip(btn, &"TooltipPanel")
	t.check(not late.visible, "a tooltip that comes up while it asks is gone at once")
	var menu2 := _tip(btn, &"")
	t.check(menu2.visible, "another popup may come up meanwhile")
	c.ask("Go up?", "Mia stays on the planet.", "Go up", "Not now", Callable(), Callable())
	t.check(not _tip(btn, &"TooltipPanel").visible, "the same after a second question on top")
	c.no_btn.pressed.emit()
	t.check(not c.is_open(), "setup: Not now closes it")
	t.check(_tip(btn, &"TooltipPanel").visible, "and tooltips come up again after it")
	sv.free()
	GameTheme.ui_scale = keep

static func _tip(at: Node, kind: StringName) -> PopupPanel:
	var p := PopupPanel.new()
	p.theme_type_variation = kind
	at.add_child(p)
	p.popup(Rect2i(20, 400, 80, 30))
	return p

# --- 3: the hint card and the PAUSED line -----------------------------------------------------------------------------

func scene_test_small3_hint_off_paused(t) -> void:
	Town.new()._with_town(t, "small3_hint/", _hint)

func _hint(t, m, _s, _pad: int) -> void:
	m.hud.notice("Setup", "The first notice makes the card.", Color(0, 0, 0, 0), 1)
	var box: Control = m.hud.notice_box
	var line: Label = m.hud.status_label
	m.sim.paused = true
	for shared in [false, true]:
		if shared:
			_shared(m)
		for vp: Vector2i in SIZES:
			_resize(m, vp)
			Town._shown(m)
			m.hud.notice(SpaceUi.HINTS["space_load"][0], SpaceUi.HINTS["space_load"][1], Color(0, 0, 0, 0), 60000)
			Town._look(m)
			var r: Rect2 = box.get_global_rect()
			print("SAY small3 hint %s shared %s: up %s %s, line %s" % [vp, shared, box.visible, r, line.get_global_rect()])
			t.check(line.is_visible_in_tree() and line.text.begins_with("PAUSED"), "%s: setup: it says PAUSED: '%s'" % [vp, line.text])
			t.check(box.visible, "%s, shared %s: the card is up" % [vp, shared])
			for b: Control in [line] + ([m.hud.letters_button, m.hud.players_chip] if shared else []):
				t.check(not box.visible or not r.intersects(b.get_global_rect()), "%s: the card %s is off %s %s" % [vp, r, b.name, b.get_global_rect()])
			t.check(not box.visible or UL._inside(r, vp), "%s: the card %s is on the screen" % [vp, r])
	_alone(m)

# --- 4: Close and the tabs of Diplomacy -------------------------------------------------------------------------------

## The height a button's box is drawn at: its own, and what the box draws outside (less than nothing: inside).
static func _drawn(b: Button) -> float:
	var sb := b.get_theme_stylebox(&"normal")
	return b.size.y + sb.expand_margin_top + sb.expand_margin_bottom

func scene_test_small3_diplomacy_head_is_flat(t) -> void:
	var keep: int = GameTheme.ui_scale
	var ul := UL.new()
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 568), Vector2i(568, 320), Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var m = ul._main_at(t, vp)
		m.hud_survival.close_help()
		m.open_diplomacy()
		var desk = m.civ_desk
		desk.solo = false                       # the tabs are there in a shared world only
		desk.show_tab("players")
		_desk_frames(ul, m, desk)
		var phone: bool = mini(vp.x, vp.y) < 600
		var tabs: Array = [desk.tab_players, desk.tab_letters, desk.tab_civs].filter(func(b): return b.is_visible_in_tree())
		t.check(not tabs.is_empty(), "%s: setup: the tabs show" % vp)
		for b: Button in tabs:
			print("SAY small3 head %s: '%s' %s, Close %s drawn %s" % [vp, b.text, b.size, desk.close_btn.size, _drawn(desk.close_btn)])
			t.check(b.size.y <= b.get_combined_minimum_size().y + 1.0, "%s: '%s' is no taller than it asks: %s" % [vp, b.text, b.size])
			t.check(absf(_drawn(desk.close_btn) - _drawn(b)) <= 1.0, "%s: Close is drawn %s high, '%s' %s" % [vp, _drawn(desk.close_btn), b.text, _drawn(b)])
			t.check(b.size.y < b.size.x, "%s: '%s' is wider than tall: %s" % [vp, b.text, b.size])
		if phone:
			t.check(desk.close_btn.size.x >= 44.0 and desk.close_btn.size.y >= 44.0, "%s: a thumb still has 44 x 44 px: %s" % [vp, desk.close_btn.size])
			(m.get_parent() as SubViewport).size = Vector2i(1280, 720)
			_desk_frames(ul, m, desk)
		t.check(not desk.close_btn.has_theme_stylebox_override(&"normal"), "%s: on a big window Close has the theme's own box" % vp)
		t.check(desk.tab_players.size_flags_vertical == Control.SIZE_FILL, "%s: and the tabs stand as before" % vp)
		desk.close()
		m.get_parent().free()
	GameTheme.ui_scale = keep

static func _desk_frames(ul, m, desk) -> void:
	for i in 4:
		ul._settle(m, [desk.root], true)
		desk._process(0.016)
		UL._scaled(m)
		UL._sort(desk.root)
