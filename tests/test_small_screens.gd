extends RefCounted
## Lane small-screens (after v0.3.2): clicks that got lost, and small layout faults on phones.

const HC = preload("res://tests/test_held_clicks.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const DeskPhone = preload("res://ui/diplo/desk_phone.gd")
const Overview = preload("res://ui/overview.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const Sim = preload("res://sim/sim.gd")
const AS = preload("res://tests/test_army_screen.gd")
const AM = preload("res://tests/test_arms_market_ui.gd")
const MT = preload("res://tests/test_mp_title.gd")
const MU = preload("res://tests/test_mp_ui.gd")
const UL = preload("res://tests/test_ui_left.gd")
const DS = preload("res://tests/test_diplo_screen.gd")
const WayFinder = preload("res://ui/diplo/way_finder.gd")
const GameTheme = preload("res://ui/game_theme.gd")

# --- Rows that fold on a narrow window ----------------------------------------------------------------------------

## A row that is too wide for a phone: a button and a long figure. `hits` counts the clicks that arrive.
class WideRow extends HBoxContainer:
	var hits := 0
	var btn := Button.new()
	func _init() -> void:
		btn.text = "Do it"
		btn.pressed.connect(func(): hits += 1)
		add_child(btn)
		for i in 2:
			var room := Control.new()
			room.custom_minimum_size = Vector2(300, 10)
			add_child(room)
	func folded() -> bool:
		return get_child_count() == 1 and get_child(0) is HFlowContainer

## The row is on the screen, its button is held, the window looks again twice, the button is let go, the window looks.
static func _hold_and_fold(t, row: WideRow, look: Callable, what: String) -> void:
	var h: Dictionary = HC._down(t, row.btn, what)
	look.call()
	look.call()
	t.check(not row.folded(), "%s: the row stays as it is while its button is held" % what)
	HC._up(h)
	t.check(row.hits == 1, "%s: the click arrives (%d)" % [what, row.hits])
	row.btn.top_level = false
	look.call()
	t.check(row.folded(), "%s: after letting go the row folds" % what)

func scene_test_fold_waits_for_a_held_button(t) -> void:
	var st := HC.Stage.new(t)
	var row := WideRow.new()
	st.root.add_child(row)
	_hold_and_fold(t, row, func(): EconPhone.settle(row, 200.0), "fold")
	st.done()

func scene_test_fold_waits_on_the_talks_desk(t) -> void:
	var st := HC.Stage.new(t)
	var panel := PanelContainer.new()
	var col := VBoxContainer.new()
	var head := HBoxContainer.new()
	var body := VBoxContainer.new()
	st.root.add_child(panel)
	panel.add_child(col)
	col.add_child(head)
	col.add_child(body)
	var desk := DeskPhone.new(panel, head, [body], [], [])
	desk.place(true, 393.0)
	desk.step()
	desk.step()
	var row := WideRow.new()
	body.add_child(row)
	desk.due = true                       # in the game the grown page says so itself, at the end of its frame
	_hold_and_fold(t, row, func(): desk.step(), "talks desk")
	st.done()

func scene_test_fold_waits_on_the_overview(t) -> void:
	var st := HC.Stage.new(t)
	st.root.size = Vector2i(393, 852)
	var s = Sim.new()
	s.new_game(424242)
	var ov = Overview.new()
	st.root.add_child(ov)
	ov.open(s)
	t.check(ov.phone, "overview: the phone layout")
	for i in 3:
		ov._fit()
	var row := WideRow.new()
	ov._cards.add_child(row)
	_hold_and_fold(t, row, func(): ov._fit(), "overview")
	st.done()

func scene_test_fold_waits_on_the_players_list(t) -> void:
	var st := HC.Stage.new(t)
	st.root.size = Vector2i(393, 852)
	var p = PlayersPanel.new()
	st.root.add_child(p)
	p.open(MU.new()._three())
	t.check(p.phone, "players: the phone layout")
	var row := WideRow.new()
	p._page.add_child(row)
	var h: Dictionary = HC._down(t, row.btn, "players")
	p._fit_phone()
	p._process(0.01)
	t.check(not row.folded(), "players: the row stays as it is while its button is held")
	HC._up(h)
	t.check(row.hits == 1, "players: the click arrives (%d)" % row.hits)
	row.btn.top_level = false
	p._process(0.01)
	t.check(row.folded(), "players: after letting go the row folds by itself")
	p.queue_free()
	MU._done()
	st.done()

# --- The title's Host list ----------------------------------------------------------------------------------------

func scene_test_host_list_waits_for_a_held_row(t) -> void:
	var st := HC.Stage.new(t)
	var mt = MT.new()
	var c: Dictionary = mt._menu(st, 1)
	var m = c.m
	m.store.create_world("Alpha", 7, 1, "Veyra")
	m.store.create_world("Beta", 8, 1, "Veyra")
	m.show_page("multiplayer")
	var other := ""
	for id in m._host_rows:
		if id != m._host_sel:
			other = id
	var late := []
	var change := func(): late.append(String(m.store.create_world("Gamma", 9, 1, "Veyra").id))
	HC._across(t, m._host_rows.get(other), "host list", change, func(): m.refresh_hosts())
	t.check(m._host_sel == other, "host list: the click picks the world (%s, wanted %s)" % [m._host_sel, other])
	if m.has_method("_hosts_again"):      # the next frame's call: all tests share one frame
		t.check(m.get_tree().process_frame.is_connected(m._hosts_again), "host list: it looks again by itself")
		m._hosts_again()
	t.check(m._host_rows.has(late[0]), "host list: after letting go the list is the new one")
	t.check(m._host_sel == other and m._host_rows[other].button_pressed, "host list: the picked world stays picked")
	mt._done(c)
	st.done()

# --- Arms market --------------------------------------------------------------------------------------------------

## "Decline all" is for the offers that stood there. One that comes in while the button is held is not declined.
func scene_test_decline_all_leaves_a_late_offer(t) -> void:
	var st := HC.Stage.new(t)
	var r: Array = AS._with_barracks(AM.SEED)
	var s = r[0]
	var seeded: Dictionary = AM.seed_market(s.colony)
	t.check(not seeded.is_empty(), "decline all: the market has offers")
	s.colony.tech.unlock_all(true)
	var m = s.colony.arms_market
	var all: Array = m.of.duplicate()
	m.of = m.of.slice(0, MarketScr.OC)
	var sent: Array = []
	var scr = AS.new()._screen(st, s)
	scr.command.connect(func(c): sent.append(c))
	scr.show_tab(ArmyScreen.T_ARMS)
	var p = scr.market
	t.check(m.offers_view().size() == 1 and p.find_child("Offer_2", true, false) == null, "decline all: one offer on the list")
	HC._across(t, p.find_child("DeclineAll", true, false), "decline all", func(): m.of = all, func(): scr._process(1.0))
	t.check(m.offers_view().size() == 2, "decline all: a second offer came in")
	HC._ordered(t, sent, {"type": "arms_offer", "id": 1, "op": "decline"}, "decline all")
	scr._process(1.0)
	t.check(p.find_child("Offer_2", true, false) != null, "decline all: the late offer is on the list")
	st.done()

# --- A building's hover box and the Build panel -------------------------------------------------------------------

const TIP := "Public - the government's. Your works crew work here.\nSawmill"

## Key 1 opens the Build panel under a still mouse: the hover box goes, and it does not come up over the panel again.
func scene_test_hover_box_keeps_off_the_build_panel(t) -> void:
	var keep: int = GameTheme.ui_scale
	var ul = UL.new()
	var m = ul._main_at(t, Vector2i(1280, 720))
	ul._settle(m, [], true)
	m.hud_survival.close_help()
	var cv = m.selection.cit_view
	m.build_mode.enter()
	ul._settle(m, [m.build_mode.dock], true)
	var dock: Rect2 = m.build_mode.dock.get_global_rect()
	t.check(m.build_mode.dock.visible and dock.has_area(), "the Build panel is open (%s)" % dock)
	var at := dock.position + Vector2(-20, dock.size.y * 0.5)       # just beside it: the box's usual place is over the panel
	if at.x < 40.0:
		at = Vector2(dock.end.x + 4.0, dock.get_center().y)
	m.mouse_override = at
	m.build_mode.leave(true)
	cv._show_tip(TIP, at, "bld:1", 0)
	cv.tip.position = dock.get_center()                              # where the player saw it
	t.check(cv.tip_layer.visible, "the hover box is up")
	m.build_mode.enter()
	t.check(m.build_mode.dock.is_visible_in_tree(), "the Build panel is open again")
	cv._hover(0.01)
	t.check(not cv.tip_layer.visible, "the Build panel came up under it: the hover box goes")
	cv._show_tip(TIP, at, "bld:1", 0)
	var tip := Rect2(cv.tip.position, cv.tip.get_combined_minimum_size())
	t.check(cv.tip_layer.visible and not tip.intersects(dock), "shown again it stands beside the panel (%s, panel %s)" % [tip, dock])
	cv._hover(0.01)
	t.check(cv.tip_layer.visible, "and it stays there")
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Key 1 under a still mouse, on a small phone: the building behind the Build panel does not get its hover box back.
func scene_test_hover_box_stays_away_under_the_build_panel(t) -> void:
	var keep: int = GameTheme.ui_scale
	var ul = UL.new()
	var m = ul._main_at(t, Vector2i(320, 568))
	m._attach(load("res://tests/test_crew_wage.gd")._town(43, true))
	m.sim.paused = true
	if m.landing_laws != null and m.landing_laws.is_open():
		m.landing_laws.close()
	ul._settle(m, [], true)
	m.hud_survival.close_help()
	var cv = m.selection.cit_view
	m.build_mode.enter()
	ul._settle(m, [m.build_mode.dock], true)
	var dock: Rect2 = m.build_mode.dock.get_global_rect()
	m.build_mode.leave(true)
	cv._process(0.3)                                                  # a scene test runs no frames: the view wakes here
	var at := dock.get_center()
	m.camera.position += (m.tile_to_screen(m.sim.colony.home) - at) / float(m.zoom)      # the crate stands where the panel opens
	var there: bool = not cv.hover_at(at).is_empty()
	t.check(there, "the crate has a hover box (panel %s, building %d)" % [dock, m.building_at(m.screen_to_tile(at))])
	if there:
		m.mouse_override = at
		for d: float in [0.01, 0.2, 0.2]:
			cv._hover(d)
		t.check(cv.tip_layer.visible, "the hover box is up at %s" % at)
		m.build_mode.enter()
		for d: float in [0.01, 0.2, 0.2, 0.2]:
			cv._hover(d)
			t.check(not cv.tip_layer.visible, "the panel is under the mouse: no hover box ('%s')" % cv.tip.position)
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The pointer goes onto a button: the hover box of the building behind it goes at once.
func scene_test_hover_box_goes_when_a_button_is_under_the_mouse(t) -> void:
	var keep: int = GameTheme.ui_scale
	var ul = UL.new()
	var m = ul._main_at(t, Vector2i(1280, 720))
	ul._settle(m, [], true)
	m.hud_survival.close_help()
	var cv = m.selection.cit_view
	var layer := CanvasLayer.new()
	layer.layer = 100
	var btn := Button.new()
	btn.position = Vector2(600, 300)
	btn.size = Vector2(80, 40)
	layer.add_child(btn)
	m.add_child(layer)
	var vp: Viewport = m.get_viewport()
	m.mouse_override = Vector2(640, 420)
	HC._move(vp, Vector2(640, 420))
	cv._show_tip(TIP, Vector2(640, 420), "bld:1", 0)
	cv._pin_t = 1.0
	cv._hover(0.01)
	t.check(cv.tip_layer.visible, "over the world the hover box stays")
	HC._move(vp, Vector2(640, 320))
	t.check(vp.gui_get_hovered_control() == btn, "the pointer is on the button (%s)" % vp.gui_get_hovered_control())
	cv._hover(0.01)
	t.check(not cv.tip_layer.visible, "the hover box goes")
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- The Diplomacy desk's search for a way -------------------------------------------------------------------------

class Endless extends RefCounted:
	func step(_us: int) -> bool:
		return false

## The line of a search that takes long counts its seconds, so the player sees that it moves.
func scene_test_desk_search_counts_its_seconds(t) -> void:
	for seed: int in [751, 752, 753, 754, 755, 756]:
		var r: Array = DS._setup(t, seed)
		if r.is_empty():
			continue
		var s = r[0]
		var f = WayFinder.new()
		f.job_fn = func(_w, _a, _b): return Endless.new()
		var no: String = WayFinder.Letters.no_land_text("Bo")
		var line := func(from: int, to: int) -> String: return String(WayFinder.words(f.ask(s, from, to, 0), no, "Bo")[0])
		t.check(line.call(1, 0) == "Finding the way to Bo's colony...", "at first: '%s'" % line.call(1, 0))
		f._run_from -= 7000
		t.check(line.call(1, 0).ends_with(" 7 s so far"), "seven seconds on: '%s'" % line.call(1, 0))
		t.check(line.call(0, 1).ends_with(" Another search goes first."), "a second one waits: '%s'" % line.call(0, 1))
		DS._end(r)
		return
	t.check(false, "no seed gave two players")

# --- The waypoint list and a tall building card on a small window --------------------------------------------------

const SIZES := [Vector2i(1280, 720), Vector2i(568, 320), Vector2i(393, 852), Vector2i(320, 568)]
const MapView = preload("res://game/map_view.gd")
const F2 = preload("res://tests/test_simfix2.gd")

static func _look_at_rows(mv) -> void:
	for i in 3:
		mv.update_frame(0.016)
		UL._scaled(mv)
		mv._layout_ui()
		UL._sort(mv)

## "Last knocked out here" was shown as "Last kn...": a name that does not fit beside its distance stands whole above it.
## A short name keeps its one line.
func scene_test_waypoint_names_are_whole(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var s = Sim.new()
		s.new_game(4242)
		var h: Vector2i = s.hero_tile()
		s.explore.knocked_out(h.x + 12, h.y)
		s.explore.waypoints.append({"id": 900, "name": "Ore", "color": 0, "x": h.x + 3, "y": h.y, "hidden": false, "auto": ""})
		s.explore.version += 1
		var mv = MapView.new()
		sv.add_child(mv)
		mv.open(s, h.x, h.y)
		_look_at_rows(mv)
		var last: Rect2
		for i in mv._row_parts.size():
			var p: Array = mv._row_parts[i]
			var row: Rect2 = p[0].get_global_rect()
			var nm: Label = p[2]
			var need: Vector2 = nm.get_theme_font(&"font").get_multiline_string_size(nm.text, HORIZONTAL_ALIGNMENT_LEFT,
				nm.size.x if nm.autowrap_mode != TextServer.AUTOWRAP_OFF else -1.0, nm.get_theme_font_size(&"font_size"))
			t.check(nm.size.x >= need.x and nm.size.y >= need.y, "%s: '%s' is whole: it has %s, needs %s" % [vp, nm.text, nm.size, need])
			t.check(nm.get_visible_line_count() == nm.get_line_count(), "%s: every line of '%s' shows: %d of %d" % [vp, nm.text, nm.get_visible_line_count(), nm.get_line_count()])
			t.check(row.grow(0.5).encloses(nm.get_global_rect()) and row.grow(0.5).encloses(p[3].get_global_rect()),
				"%s: '%s' and its distance are in their row %s: %s, %s" % [vp, nm.text, row, nm.get_global_rect(), p[3].get_global_rect()])
			t.check(i == 0 or row.position.y >= last.end.y, "%s: row %d is below the one before it (%s, %s)" % [vp, i, row, last])
			last = row
			if nm.text == "Ore":
				t.check(is_equal_approx(row.size.y, GameTheme.px(MapView.WP_ROW_H)) and p[3].get_global_rect().position.x > nm.get_global_rect().position.x,
					"%s: a short name keeps its one line: %s" % [vp, row])
		sv.queue_free()
	GameTheme.ui_scale = keep

## A level 3 farm's card fits a 568x320 window's height, so it lay over the hotbar and the menu bar. Its middle scrolls now.
## How tall the card is depends on the town, so an empty box in its middle part takes it through every height.
## At 1280x720 the plain card does not scroll.
func scene_test_farm_card_keeps_off_the_bars(t) -> void:
	var keep: int = GameTheme.ui_scale
	var ul = UL.new()
	for vp: Vector2i in [Vector2i(568, 320), Vector2i(1280, 720)]:
		var m = ul._main_at(t, vp)
		m.hud_survival.close_help()
		var c = m.sim.colony
		var at: Vector2i = F2.new()._spot(m.sim, "farm", c.home)
		var b: Dictionary = c._new_building("farm", at.x, at.y)
		c._add_building(b)
		c.debug_complete(int(b.id))
		t.check(c._econ_level(b, 2) and c._econ_level(b, 3), "the farm grows to level 3")
		m.selected_id = int(b.id)
		m.hud_colony.show_building(m.sim, int(b.id))
		ul._settle(m, [], true)
		var h = m.hud_colony
		var scrolls := func() -> bool: return h._mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
		if vp.y >= 360:
			t.check(h.panel.is_visible_in_tree() and not scrolls.call(), "%s: the card is open and its middle part does not scroll" % vp)
			m.get_parent().queue_free()
			continue
		var more := Control.new()
		h._mid.add_child(more)
		for add in range(0, 161, 10):
			more.custom_minimum_size.y = add
			ul._settle(m, [], true)
			var card: Rect2 = h.panel.get_global_rect()
			t.check(h.panel.is_visible_in_tree() and Rect2(Vector2.ZERO, Vector2(vp)).encloses(card), "%s, %d px more: the card %s is on the screen" % [vp, add, card])
			t.check(not card.intersects(h._hotbar_rect()) and not card.intersects(h.menu_bar_rect()),
				"%s, %d px more: the card %s is clear of the hotbar %s and the menu bar %s" % [vp, add, card, h._hotbar_rect(), h.menu_bar_rect()])
		t.check(scrolls.call(), "%s: the tallest card's middle part scrolls" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep
