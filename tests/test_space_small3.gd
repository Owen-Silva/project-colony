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
	Town._look(m)
	Town._look(m)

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
	var spot: Vector2i = u.good_spots(to, 0)[0]
	Fly._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	Fly._arrive(u, id)
	m.show_body(to)
	m._process(0.016)
	var card = m.space_ui.card
	for vp: Vector2i in SIZES:
		m.space_ui.open_ship(id)
		_resize(m, vp)
		t.check(card.is_visible_in_tree(), "%s: setup: the ship's card is up" % vp)
		_clear(t, m, vp, "the ship", card)
		Clicks.click_at(m.get_viewport(), card.close_btn.get_global_rect().get_center())
		t.check(not card.is_visible_in_tree(), "%s: a click on the ship's X closes its card" % vp)
	_alone(m)

## The badges are up, on the screen, and off the card.
func _clear(t, m, vp: Vector2i, what: String, card: Control) -> void:
	var r: Rect2 = card.get_global_rect()
	for b: Control in [m.hud.letters_button, m.hud.players_chip, m.hud.status_label]:
		var br: Rect2 = b.get_global_rect()
		print("SAY small3 badges %s %s: %s %s, card %s" % [vp, what, b.name, br, r])
		t.check(b.is_visible_in_tree() and UL._inside(br, vp), "%s, %s: setup: %s is on the screen: %s" % [vp, what, b.name, br])
		t.check(not br.intersects(r), "%s, %s: %s %s is off the card %s" % [vp, what, b.name, br, r])
	t.check(UL._inside(r, vp), "%s, %s: the card %s is on the screen" % [vp, what, r])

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
	sv.free()
	GameTheme.ui_scale = keep

static func _tip(at: Node, kind: StringName) -> PopupPanel:
	var p := PopupPanel.new()
	p.theme_type_variation = kind
	at.add_child(p)
	p.popup(Rect2i(20, 400, 80, 30))
	return p
