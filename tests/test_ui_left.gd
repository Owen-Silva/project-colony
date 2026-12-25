extends RefCounted
## Lane ui-left: no panel stands on another one. Rectangles measured on a real main at 1280x720 and 1920x1080: the Build
## dock and the resource box, the Diplomacy desk and the clock card, news and the desk, the map's ARMY panel and an open
## building panel, the Players window and the screen.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const MC = preload("res://tests/test_map_click.gd")
const PC = preload("res://tests/test_polish_1210c.gd")
const WV = preload("res://tests/test_worldview.gd")
const BorderLayer = preload("res://game/border_layer.gd")
const LettersButton = preload("res://ui/letters/letters_button.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const SHORT := "3 buildings finished"
const LONG := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."

func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	Sim.citizens_new_worlds = true
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "uileft_saves/"
	m.worlds_dir = t.tmp_dir + "uileft_worlds/"
	sv.add_child(m)
	Sim.citizens_new_worlds = false
	m.quick_path = m.save_dir + "quick.json"
	_scaled(m)
	m.set_hand("")
	m.sim.step()
	m.cit_ui.sync()
	m.sim.paused = true
	return m

static func _scaled(n: Node) -> void:
	for sc in n.find_children("ThemeScaler", "", true, false):
		sc._check()

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## Frames as the running game has them, with the containers sorted in between (headless tests get no idle frame).
## A panel first made in a frame guesses the shared scale from the root window. In the game that is the screen; here it
## is the small headless window. With `own_scale` the scalers set it back after every frame (nits-2d). The dock and storm
## tests do not ask for it: at the true scale the resource bar is as tall as the storm card, so nothing there would move.
func _settle(m, more: Array = [], own_scale := false) -> void:
	for i in 5:
		m._process(0.3)
		if own_scale:
			_scaled(m)
		for r in [m.hud_colony.root, m.hud_survival.root, m.hud.root] + more:
			_sort(r)
		var card: Control = m.hud_survival._card
		card.size = card.size.max(card.get_combined_minimum_size())
		m.hud_colony._place_panel()
		m.hud._place_toast()

## Fills the colony's storage, so the STORAGE FULL banner stands under the resource box.
static func _fill(c) -> void:
	c.stock[Defs.Res.LOGS] += c.capacity() + 50

static func _inside(r: Rect2, vp: Vector2i) -> bool:
	return r.has_area() and Rect2(Vector2.ZERO, Vector2(vp)).encloses(r)

func scene_test_ui_left_dock_clear_of_the_resource_box(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		_settle(m)
		t.check(m.hud_colony.cit_label.is_visible_in_tree() and m.hud_colony.cit_label.text.begins_with("Approval"),
			"%s: the resource box shows Approval ('%s')" % [vp, m.hud_colony.cit_label.text])
		m.build_mode.enter()
		var panel = m.build_mode.dock
		var scroll: ScrollContainer = panel.scroll
		var row: Control
		var row_pos := Vector2.ZERO
		var hard := 0
		var calm_top := 0.0
		var calm_height := 0.0
		for storm in [false, true, false]:
			m.sim.storm_t = 0
			m.sim.storm_next = m.sim.tick + (Defs.STORM_WARN / 2 if storm else Defs.STORM_WARN * 4)
			_settle(m, [panel])
			m.build_mode.camera_px(Vector2.ZERO, 1.0)
			_sort(panel)
			var dock: Rect2 = panel.get_global_rect()
			var box: Rect2 = m.hud_colony.top_rect()
			var card: Rect2 = m.hud_survival.card_rect()
			if row == null:
				calm_top = dock.position.y
				calm_height = card.size.y
				# Leave one pixel so a storm needs the new scroll range.
				var bar := scroll.get_v_scroll_bar()
				scroll.scroll_vertical = int(bar.max_value - bar.page) - 1
				_sort(scroll)
				for child in panel.list.get_children():
					if child is PanelContainer and child.visible:
						row = child
				row_pos = row.global_position
			t.check((card.size.y > calm_height) == storm, "%s: storm warning changes clock height" % vp)
			t.check((dock.position.y > calm_top) == storm, "%s: dock follows the warning" % vp)
			t.check(scroll.get_global_rect().has_point(row.get_global_rect().get_center()), "%s: %s in view" % [vp, row.name])
			t.check(row.global_position == row_pos, "%s storm %s: %s moved from %s to %s" % [vp, storm, row.name, row_pos, row.global_position])
			print("SAY ui-left dock %s storm %s: dock %s box %s card %s" % [vp, storm, dock, box, card])
			hard += int(box.position.x < dock.end.x)
			t.check(m.build_mode.active and m.build_mode.dock.is_visible_in_tree() and box.has_area() and card.has_area(), "%s: all three are up" % vp)
			t.check(not dock.intersects(box), "%s storm %s: the dock %s and the resource box %s" % [vp, storm, dock, box])
			t.check(not dock.intersects(card), "%s storm %s: the dock %s and the clock card %s" % [vp, storm, dock, card])
			t.check(_inside(dock, vp), "%s storm %s: the dock %s is on screen" % [vp, storm, dock])
			var menu: Rect2 = m.hud_colony.menu_bar_rect()
			t.check(not menu.has_area() or not dock.intersects(menu), "%s storm %s: the dock %s and the menu bar %s" % [vp, storm, dock, menu])
		print("SAY ui-left dock %s: the box reaches over the dock's columns in %d of 3" % [vp, hard])
		# With the resource box out of the way the dock sits just below the clock.
		m.hud_colony._res_bar.visible = false
		m.build_mode.camera_px(Vector2.ZERO, 1.0)
		var card_bottom: float = m.hud_survival.card_rect().end.y
		t.check(panel.position.y == card_bottom + 4 * GameTheme.ui_scale, "%s: no space reserved for warnings" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## A storm warning opens (the clock card grows, the dock's list gets shorter) and closes again: the rows stay where they
## are with the list at the top, in the middle and at its very end, and the list comes back to where it was.
func scene_test_ui_left_dock_rows_still_at_top_middle_end(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		_settle(m)
		m.build_mode.enter()
		var panel = m.build_mode.dock
		var scroll: ScrollContainer = panel.scroll
		var bar := scroll.get_v_scroll_bar()
		for at in ["top", "middle", "end"]:
			_storm(m, panel, false)
			var last := int(bar.max_value - bar.page)
			t.check(last > 100, "%s: the list scrolls (%d)" % [vp, last])
			scroll.scroll_vertical = {"top": 0, "middle": last / 2, "end": last}[at]
			_sort(scroll)
			var was := scroll.scroll_vertical
			var seen := scroll.get_global_rect()
			var row: Control
			for child in panel.list.get_children():
				if child is PanelContainer and child.visible and seen.encloses(child.get_global_rect()):
					row = child
			t.check(row != null, "%s %s: a whole row is in view" % [vp, at])
			if row == null:
				continue
			var y := row.global_position.y
			var top: float = panel.position.y
			_storm(m, panel, true)
			t.check(panel.position.y > top, "%s %s: the warning moves the dock down" % [vp, at])
			t.check(row.global_position.y == y, "%s %s: warning opens, %s moved from %s to %s" % [vp, at, row.name, y, row.global_position.y])
			t.check(panel._clock_shift == 0, "%s %s: no shift left over" % [vp, at])
			_storm(m, panel, false)
			t.check(row.global_position.y == y and scroll.scroll_vertical == was,
				"%s %s: warning closes, %s at %s (was %s), list at %d (was %d)" % [vp, at, row.name, row.global_position.y, y, scroll.scroll_vertical, was])
		# A shift nothing used up goes stale: it never moves the list on a later size change.
		scroll.scroll_vertical = 50
		_sort(scroll)
		panel.follow_clock(20)
		panel._shift_frame -= 2
		panel.size.y -= 30
		_sort(panel)
		t.check(scroll.scroll_vertical == 50 and panel._clock_shift == 0, "%s: a stale shift moved the list to %d" % [vp, scroll.scroll_vertical])
		# A list that fits whole has nothing to scroll and keeps no shift.
		panel.list.visible = false
		_sort(panel)
		_sort(panel)
		panel.follow_clock(20)
		t.check(bar.max_value <= bar.page and panel._clock_shift == 0, "%s: a short list keeps no shift" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Lane click-1222: the pointer rests on a chip while the clock card changes. The dock stays under it, so the click hits
## the chip aimed at, and follows the card once the pointer leaves or has rested for build_mode.AIM_S.
func scene_test_ui_left_dock_waits_for_the_pointer(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		_settle(m)
		m.build_mode.enter()
		var panel = m.build_mode.dock
		for on: bool in [true, false]:
			var what := "%s, the warning %s" % [vp, "opens" if on else "closes"]
			m.mouse_override = Vector2(vp) / 2.0
			_storm(m, panel, not on)
			var top: float = panel.position.y
			var chip: Control = panel._cat_chips.values()[0]
			m.mouse_override = chip.get_global_rect().get_center()
			_storm(m, panel, on)
			t.check(panel.position.y == top and chip.get_global_rect().has_point(m.mouse_override),
				"%s: the dock waits for the pointer (%s, was %s)" % [what, panel.position.y, top])
			m.mouse_override = Vector2(vp) / 2.0
			m.build_mode.camera_px(Vector2.ZERO, 1.0)
			_sort(panel)
			var now: float = panel.position.y
			m.build_mode._layout_dock(false)
			t.check((now > top if on else now < top) and now == panel.position.y,
				"%s: it follows the card once the pointer is away (dock %s, was %s, laid out anew %s; card %s, bar %s)" % [
				what, now, top, panel.position.y, m.build_mode._clock_rect(), m.build_mode._bar_rect()])
			# a pointer that never leaves (a phone's last tap) holds it for a while only
			m.mouse_override = chip.get_global_rect().get_center()
			_storm(m, panel, not on)
			for i in ceili(m.build_mode.AIM_S / m.build_mode.REFRESH_S) + 1:
				m.build_mode.camera_px(Vector2.ZERO, 1.0)
			t.check(panel.position.y == top, "%s: a resting pointer holds it for %d s only" % [what, m.build_mode.AIM_S])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

static func _storm_at(m, on: bool) -> void:
	m.sim.storm_t = 0
	m.sim.storm_next = m.sim.tick + (Defs.STORM_WARN / 2 if on else Defs.STORM_WARN * 4)

func _storm(m, panel, on: bool) -> void:
	_storm_at(m, on)
	_settle(m, [panel])
	m.build_mode.camera_px(Vector2.ZERO, 1.0)
	_sort(panel)

func scene_test_ui_left_command_goals_and_tower_hint(t) -> void:
	var towers = load("res://game/levels_view.gd")
	var keep := GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		m.get_node("Alerts").poll()
		var goals = m.get_node("GoalCards")
		m.command.enter()
		_scaled(m)
		_settle(m, [goals.root])
		# Full labels with the minimap on the right and no crew count.
		var k := GameTheme.ui_scale
		m.minimap.visible = true
		m.minimap._layout()
		m.command.crew_chip.visible = false
		m.command._place_card()
		var cmd: Rect2 = m.command.card.get_global_rect()
		goals.refresh()
		t.check(goals.shown == "wait" and goals.placed.has_area(), "%s: Goals button visible" % vp)
		t.check(cmd.has_area() and not goals.placed.intersects(cmd), "%s: Goals %s clear of COMMAND %s" % [vp, goals.placed, cmd])
		m.hud.notice(towers.HINT_TITLE, towers.HINT_LINE, Color.TRANSPARENT, 14000)
		var hint: Rect2 = m.hud.notice_box.get_global_rect()
		t.check(m.hud.notice_box.visible and _inside(hint, vp) and not hint.intersects(cmd) and not hint.intersects(goals.placed),
			"%s: tower hint %s clears the buttons" % [vp, hint])
		var tip: CanvasLayer = m.selection.cit_view.tip_layer
		goals._show("strip")
		t.check(tip.layer > goals.layer, "%s: citizen hover above goal cards" % vp)
		goals._show("panel")
		t.check(tip.layer < goals.layer, "%s: modal choice stays above the hover" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## In a phone-shaped window the COMMAND card reaches over the left column: the Goals button starts below it.
func scene_test_ui_left_goals_below_command_in_a_narrow_window(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		m.get_node("Alerts").poll()
		var goals = m.get_node("GoalCards")
		m.command.enter()
		_scaled(m)
		_settle(m, [goals.root])
		m.command._place_card()
		var cmd: Rect2 = m.command.card.get_global_rect()
		goals.refresh()
		print("SAY ui-left narrow %s: Goals %s %s, COMMAND %s" % [vp, goals.shown, goals.placed, cmd])
		t.check(goals.shown == "wait" and goals.placed.has_area(), "%s: Goals button visible" % vp)
		# phone-hud: on a phone the bar no longer dodges the small map (the map gives way), so at 393 it stands in the
		# middle and leaves the Goals button its own column. Where the columns meet the button goes below, as before.
		var meet: bool = goals._cols_meet(cmd, goals.placed)
		t.check(meet or vp.x >= 393, "%s: the columns meet: Goals %s, COMMAND %s" % [vp, goals.placed, cmd])
		t.check(not goals.placed.grow(3 * GameTheme.ui_scale - 0.5).intersects(cmd), "%s: Goals %s clear of COMMAND %s" % [vp, goals.placed, cmd])
		t.check(not meet or goals.placed.position.y >= cmd.end.y + 3 * GameTheme.ui_scale, "%s: Goals %s below COMMAND %s" % [vp, goals.placed, cmd])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The desk is opened again under the card, banner and news as they stand now (join-wait: an open desk does not move, so
## what is over it counts when it is opened; the test below used to change them under the open desk).
func _reopen(m, desk) -> void:
	desk.close()
	_settle(m)
	m.open_diplomacy()
	_scaled(m)
	desk.close()                     # (made in this frame, it guessed the scale from the small headless window)
	m.open_diplomacy()

## join-wait: what stands over the open desk went, the desk moved, and a click landed beside its button (the two-player
## test, STORAGE FULL). An open desk stays; it is placed when it is opened and when the game window changes size.
func scene_test_open_desk_stays_when_the_banner_or_the_storm_goes(t) -> void:
	var keep: int = GameTheme.ui_scale
	var counts := {"STORAGE FULL": 0, "storm": 0}    # sizes where it changes the place a desk opened now would get
	for vp: Vector2i in SIZES + [Vector2i(393, 852), Vector2i(320, 640)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_settle(m)
		m.open_diplomacy()
		var desk = m.civ_desk
		var logs: int = m.sim.colony.stock[Defs.Res.LOGS]
		for what: String in counts:
			var tops := []
			var was := Rect2()
			var btn := Vector2.ZERO
			for on in [true, false, true]:
				m.sim.storm_t = 0
				m.sim.storm_next = m.sim.tick + (Defs.STORM_WARN / 2 if on and what == "storm" else Defs.STORM_WARN * 4)
				m.sim.colony.stock[Defs.Res.LOGS] = logs
				if on and what == "STORAGE FULL":
					_fill(m.sim.colony)
				_settle(m, [desk.root])
				if tops.is_empty():
					_reopen(m, desk)
				for i in 4:
					desk._process(0.016)
				_sort(desk.root)
				if tops.is_empty():
					was = desk.panel.get_global_rect()
					btn = desk.close_btn.global_position
				tops.append(desk._top_px(float(GameTheme.ui_scale), desk.panel.position.x))
				t.check(desk.panel.get_global_rect() == was and desk.close_btn.global_position == btn,
					"%s: opened under %s, it is there now: %s; the desk stays at %s (%s)" % [vp, what, on, was, desk.panel.get_global_rect()])
			counts[what] += int(tops[0] != tops[1])
		m.sim.colony.stock[Defs.Res.LOGS] = logs
		desk.close()
		m.get_parent().queue_free()
	for what: String in counts:
		t.check(counts[what] >= 1, "%s changes where a desk opens (%d of 4 sizes)" % [what, counts[what]])
	GameTheme.ui_scale = keep

## build-smooth: the open desk keeps its place (above), so a storm warning that started under it added its line to the
## clock card half behind the desk. The desk says what it hides, and neither the desk, a row nor a button moves for it.
func scene_test_open_desk_says_a_storm_warning_it_hides(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hid := 0
	for vp: Vector2i in SIZES + [Vector2i(393, 852), Vector2i(320, 568)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_storm_at(m, false)
		_settle(m, [], true)
		m.open_diplomacy()
		var desk = m.civ_desk
		var was := {}
		var at := Rect2()
		for on: bool in [false, true, false]:
			_storm_at(m, on)
			for i in 4:
				_settle(m, [desk.root], true)
				desk._process(0.016)
				_scaled(m)
				_rewrap(desk.root)
				_sort(desk.root)
			var dr: Rect2 = desk.panel.get_global_rect()
			var said: Array = _words(desk.panel).filter(func(w): return String(w[0]).begins_with("Storm coming in"))
			var line: Rect2 = m.hud_survival.weather_label.get_global_rect()
			var hidden: bool = on and line.intersects(dr)
			print("SAY storm on the desk %s, storm %s: desk %s card %s its line %s said %s" % [vp, on, dr, m.hud_survival.card_rect(), line, said])
			t.check((m.sim.storm_warning() >= 0) == on and m.hud_survival.weather_label.is_visible_in_tree() == on, "%s: the clock card warns: %s" % [vp, on])
			t.check(said.size() == int(hidden), "%s, storm %s: the card's line is hidden: %s, the desk says %s" % [vp, on, hidden, said])
			for w: Array in said:
				t.check(dr.encloses(w[1]) and Rect2(Vector2.ZERO, Vector2(vp)).encloses(w[1]), "%s: %s stands whole on the desk %s" % [vp, w, dr])
				for o: Array in _words(desk.panel):
					t.check(o[0] == w[0] or not (o[1] as Rect2).intersects(w[1]), "%s: the warning %s lies on %s" % [vp, w, o])
			hid += int(hidden)
			var now := {}
			for b: Button in desk.panel.find_children("*", "Button", true, false):
				if b.is_visible_in_tree():
					now[b] = b.global_position
			if was.is_empty():
				was = now
				at = dr
			t.check(dr == at and now == was, "%s, storm %s: the desk and its buttons stay (%s, was %s)" % [vp, on, dr, at])
		# the same with the real weather on, where the card's weather line says it
		var tile: Vector2i = m.sim.hero_tile() if m.sim.has_method("hero_tile") else Vector2i(m.sim.hero_x / Defs.SUB, m.sim.hero_y / Defs.SUB)
		m.sim._wx_start(false)
		Weather.force(m.sim, Weather.RAIN, tile.x, tile.y, 1500, 3)
		Weather.refresh(m.sim)
		for i in 4:
			_settle(m, [desk.root], true)
			desk._process(0.016)
			_scaled(m)
			_rewrap(desk.root)
			_sort(desk.root)
		var chip = m.hud_survival.weather_chip
		var under: bool = chip.get_global_rect().intersects(desk.panel.get_global_rect())
		var told: Array = _words(desk.panel).filter(func(w): return w[0] == chip.label.text)
		print("SAY storm on the desk %s, weather on: chip '%s' %s under %s said %s" % [vp, chip.label.text, chip.get_global_rect(), under, told])
		t.check(chip.storm(), "%s: the weather line warns of the storm ('%s')" % [vp, chip.label.text])
		t.check(told.size() == int(under) and desk.panel.get_global_rect() == at, "%s: the weather line is hidden: %s, the desk says %s" % [vp, under, told])
		desk.close()
		m.get_parent().queue_free()
	t.check(hid >= 2, "a warning starts behind the open desk at %d of 4 sizes" % hid)
	GameTheme.ui_scale = keep

## The same for the multiplayer line, whose strip grows when the line has to go under other controls.
func scene_test_open_desk_stays_when_a_notice_comes_or_goes(t) -> void:
	var keep: int = GameTheme.ui_scale
	var lower := 0
	for vp: Vector2i in SIZES + [Vector2i(393, 852), Vector2i(320, 640)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_settle(m)
		m.open_diplomacy()
		var desk = m.civ_desk
		_reopen(m, desk)
		var plain: float = desk.panel.position.y
		var line: float = 40.0 * GameTheme.ui_scale
		for first: float in [line, 0.0]:
			desk.close()
			m.hud._line_h = first            # the strip of the line under the resource bar, as _place_session_line sets it
			m.open_diplomacy()
			desk._process(0.016)
			_sort(desk.root)
			var was: Rect2 = desk.panel.get_global_rect()
			var btn: Vector2 = desk.close_btn.global_position
			lower += int(first > 0.0 and was.position.y > plain)
			for now: float in [line - first, first, line - first]:
				m.hud._line_h = now
				for i in 4:
					desk._process(0.016)
				_sort(desk.root)
				t.check(desk.panel.get_global_rect() == was and desk.close_btn.global_position == btn,
					"%s: opened with a line of %d, now %d: the desk stays at %s (%s)" % [vp, first, now, was, desk.panel.get_global_rect()])
		if vp == SIZES[0]:
			m.hud._line_h = 0.0
			(m.get_parent() as SubViewport).size = SIZES[1]
			_scaled(m)
			_settle(m, [desk.root])
			for i in 4:
				desk._process(0.016)
			var k := float(GameTheme.scale_for(Vector2(SIZES[1])))
			t.check(desk.root.size == Vector2(SIZES[1]) and desk.panel.position.y == desk._top_px(k, desk.panel.position.x),
				"a bigger window: the desk is placed again (%s in %s)" % [desk.panel.get_global_rect(), desk.root.size])
		desk.close()
		m.get_parent().queue_free()
	t.check(lower >= 2, "opened under a line the desk starts lower (%d of 4 sizes)" % lower)
	GameTheme.ui_scale = keep

func scene_test_ui_left_desk_clear_of_card_and_news(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		m.open_diplomacy()
		_scaled(m)
		var desk = m.civ_desk
		t.check(desk != null and desk.is_open(), "%s: L opens the desk" % vp)
		if desk == null:
			m.get_parent().queue_free()
			continue
		var plain := 0.0
		for storm in [false, true]:
			m.sim.storm_t = 0
			m.sim.storm_next = m.sim.tick + (Defs.STORM_WARN / 2 if storm else Defs.STORM_WARN * 4)
			t.check((m.sim.storm_warning() >= 0) == storm, "%s: the sim warns of a storm: %s" % [vp, storm])
			_reopen(m, desk)
			for msg in [SHORT, LONG]:
				m.hud.toast(msg)
				_settle(m, [desk.root])
				desk._process(0.016)
				_sort(desk.root)
				m.hud._place_toast()
				var tag := "%s storm %s, %s news" % [vp, storm, "short" if msg == SHORT else "long"]
				var card: Rect2 = m.hud_survival.card_rect()
				var dr: Rect2 = desk.panel.get_global_rect()
				var box: PanelContainer = m.hud.toast_box
				var tr: Rect2 = box.get_global_rect()
				print("SAY ui-left desk %s: desk %s card %s toast %s over %s" % [tag, dr, card, tr, m.hud.toast_over])
				t.check(card.has_area() and _inside(dr, vp), "%s: card %s, desk on screen %s" % [tag, card, dr])
				t.check(not dr.intersects(card), "%s: the desk %s and the clock card %s" % [tag, dr, card])
				t.check(not dr.intersects(m.hud_colony.top_rect()), "%s: the desk and the resource box" % tag)
				t.check(box.visible and _inside(tr, vp), "%s: the news is on screen %s" % [tag, tr])
				t.check(not tr.intersects(card), "%s: the news %s and the clock card %s" % [tag, tr, card])
				if m.hud.toast_over:
					var head: Rect2 = (desk.panel.find_child("Header", true, false) as Control).get_global_rect()
					t.check(dr.encloses(tr), "%s: the news %s stands whole on the desk %s" % [tag, tr, dr])
					t.check(not tr.intersects(head), "%s: the news %s and the desk's title row %s" % [tag, tr, head])
					t.check(_layer(box) > _layer(desk.panel), "%s: the news is drawn above the desk (%d, %d)" % [tag, _layer(box), _layer(desk.panel)])
				else:
					t.check(not tr.intersects(dr), "%s: the news %s half behind the desk %s" % [tag, tr, dr])
				if msg == SHORT:
					t.check(not m.hud.toast_over, "%s: one line of news fits above the desk" % tag)
			if not storm:
				plain = m.hud_survival.card_rect().size.y
			else:
				t.check(m.hud_survival.card_rect().size.y > plain, "%s: the storm warning makes the card taller" % vp)
		# the storage is full too: no half banner sticks out over the desk, short news stands off the desk
		_fill(m.sim.colony)
		for storm in [false, true]:
			m.sim.storm_t = 0
			m.sim.storm_next = m.sim.tick + (Defs.STORM_WARN / 2 if storm else Defs.STORM_WARN * 4)
			_reopen(m, desk)
			for msg in [SHORT, LONG]:
				m.hud.toast(msg)
				_settle(m, [desk.root])
				desk._process(0.016)
				_sort(desk.root)
				m.hud._place_toast()
				var tag := "%s full, storm %s, %s news" % [vp, storm, "short" if msg == SHORT else "long"]
				var bn: Rect2 = m.hud_survival.banner_rect()
				var dr: Rect2 = desk.panel.get_global_rect()
				var tr: Rect2 = m.hud.toast_box.get_global_rect()
				print("SAY ui-left desk %s: desk %s card %s banner %s news %s over %s" % [tag, dr, m.hud_survival.card_rect(), bn, tr, m.hud.toast_over])
				t.check(bn.has_area() and _inside(dr, vp), "%s: the banner is up %s, desk %s" % [tag, bn, dr])
				var drawn: bool = m.hud_survival.banner.modulate.a > 0.0
				t.check(not drawn or not dr.intersects(bn), "%s: the desk %s cuts the banner %s" % [tag, dr, bn])
				t.check(not dr.intersects(m.hud_survival.card_rect()), "%s: the desk %s and the clock card" % [tag, dr])
				t.check(_inside(tr, vp) and not tr.intersects(m.hud_survival.card_rect()), "%s: the news %s and the clock card" % [tag, tr])
				if msg == SHORT:
					t.check(not m.hud.toast_over and not tr.intersects(dr) and not (drawn and tr.intersects(bn)), "%s: short news %s covers nothing (desk %s, banner %s)" % [tag, tr, dr, bn])
					t.check(not tr.intersects(m.hud.status_label.get_global_rect()), "%s: short news %s and the Zoom line %s" % [tag, tr, m.hud.status_label.get_global_rect()])
				else:
					t.check(dr.encloses(tr) or not dr.intersects(tr), "%s: the news %s is half behind the desk %s" % [tag, tr, dr])
		desk.close()
		t.check(m.hud_survival.banner.visible and m.hud_survival.banner.modulate.a == 1.0, "%s: the desk closed: the banner is drawn again" % vp)
		m.hud.toast(SHORT)
		_settle(m)
		t.check(not m.hud.toast_over and m.hud.toast_box.get_parent() == m.hud.root, "%s: the desk closed: the news is back in the HUD" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Lane nits-2: a waypoint near the top edge stood half under the resource bar, its name wholly. The layer
## places its pins and names here without drawing them (`dry`: the engine only draws inside a frame).
func scene_test_nits2_pins_stand_whole_below_the_bar(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(393, 852)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_settle(m)
		var mk = m.wp_markers
		var ex = mk._ex(m.sim)
		var h: Vector2i = m.sim.hero_tile()
		var ppt: float = Defs.TILE_PX * m.zoom
		var bar: float = m.hud_colony.top_rect().end.y
		t.check(bar > 0.0, "%s: the resource bar is up" % vp)
		var up0 := int((vp.y * 0.5 - bar) / ppt)
		var seen := 0
		for up in range(maxi(1, up0 - 4), up0 + 3):
			ex.waypoints.clear()
			ex.waypoints.append({"id": 900 + up, "x": posmod(h.x + 1, Defs.WORLD_W), "y": h.y - up, "name": "Lake", "color": 2, "hidden": false, "auto": ""})
			ex.version += 1
			mk._process(0.016)
			mk.dry = true
			mk._draw_markers()
			for r: Rect2 in mk.mark_rects():
				seen += 1
				t.check(r.position.y >= bar, "%s: a waypoint %d tiles up: %s is under the bar, which ends at %.0f" % [vp, up, r, bar])
		t.check(seen >= 8, "%s: pins and names were drawn (%d)" % [vp, seen])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Lane nits-2: five waypoints on one tile just under the bar: the first ones take the free spots beside the pin, and the
## names left over went to the usual spot above it, under the bar. The camera glides over four tiles, 3 px a step.
func scene_test_nits2_crowded_names_stay_out_of_the_bar(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(393, 852)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_settle(m)
		var mk = m.wp_markers
		var ex = mk._ex(m.sim)
		var h: Vector2i = m.sim.hero_tile()
		var ppt: float = Defs.TILE_PX * m.zoom
		var bar: float = m.hud_colony.top_rect().end.y
		var up0 := int((vp.y * 0.5 - bar) / ppt)
		var crowded := 0
		# In a narrow window the first column lies under the minimap, where names are left out: a second one, clear of it.
		for dx: int in ([1, -2] if vp.x < 1024 else [1]):
			ex.waypoints.clear()
			for i in 5:
				ex.waypoints.append({"id": 900 + i, "x": posmod(h.x + dx, Defs.WORLD_W), "y": h.y - up0, "name": "Lake", "color": 2, "hidden": false, "auto": ""})
			ex.version += 1
			mk._process(0.016)
			mk.dry = true
			var cam: Vector2 = mk._k_cam
			for step in range(int(-3.0 * ppt), int(ppt), 3):
				mk._k_cam = cam + Vector2(0.0, step / float(m.zoom))
				mk._draw_markers()
				var rects: Array = mk.mark_rects()
				for r: Rect2 in rects:
					t.check(r.position.y >= bar, "%s, column %d, camera %d px on: %s is under the bar, which ends at %.0f" % [vp, dx, step, r, bar])
				if rects.size() == 15:         # five pins on their tile, each with its name and its distance
					var pin: Rect2 = rects[0]
					if pin.position.y - 3.0 * GameTheme.ui_scale - (rects[1] as Rect2).size.y < bar:
						crowded += 1
			mk._k_cam = cam
		t.check(crowded > 0, "%s: the names had no room above their pins at %d places" % [vp, crowded])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The words of `n` a player can see: labels and buttons with text, cut to the lists they scroll in.
static func _words(n: Control) -> Array:
	var out := []
	for c: Control in n.find_children("*", "Label", true, false) + n.find_children("*", "Button", true, false):
		if String(c.get("text")) == "" or not c.is_visible_in_tree():
			continue
		var r := c.get_global_rect()
		var p := c.get_parent()
		while p != null and p != n:
			if p is ScrollContainer or (p is Control and p.clip_contents):      # what is cut off is not on the screen
				r = r.intersection((p as Control).get_global_rect())
			p = p.get_parent()
		if r.has_area():
			out.append([String(c.get("text")), r])
	return out

## A wrapped text learns its new height only when it is drawn, and nothing is drawn in a headless test: ask it.
static func _rewrap(n: Node) -> void:
	if (n is Label and n.autowrap_mode != TextServer.AUTOWRAP_OFF) or (n is RichTextLabel and n.fit_content):
		n.update_minimum_size()
	for c in n.get_children():
		_rewrap(c)

## A page measures itself again once its wrapped lines have their width, as the running game's refreshes do. A headless
## test opens a page in one frame: the first measure sees lines one word wide, and the page stays far too tall.
static func _refit(scr) -> void:
	_rewrap(scr.root)
	for f in ["_relayout", "_fit"]:
		if scr.has_method(f):
			scr.call(f)
			break
	# the box that centres the page grew with it, and goes back to the window's size only when it is measured again (the
	# engine does that at the end of a frame): the offset ends as it was
	for c in scr.root.get_children():
		if c is Container:
			c.offset_bottom += 1.0
			c.offset_bottom -= 1.0

## Lane nits-2: long news on the open Diplomacy desk covered the desk's first line of words. The desk keeps an empty
## strip for it, and takes it back when the news ends.
func scene_test_nits2_news_covers_no_words_of_the_desk(t) -> void:
	var keep: int = GameTheme.ui_scale
	var stood := 0
	for vp: Vector2i in SIZES + [Vector2i(393, 852)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_fill(m.sim.colony)
		m.open_diplomacy()
		_scaled(m)
		var desk = m.civ_desk
		_settle(m, [desk.root])
		m.hud.toast(LONG)
		for i in 3:
			_settle(m, [desk.root])
			desk._process(0.016)
			_sort(desk.root)
		m.hud._place_toast()
		var strip: Control = desk.panel.find_child("NewsRoom", true, false)
		var tr: Rect2 = m.hud.toast_box.get_global_rect()
		print("SAY nits2 desk %s: desk %s news %s over %s strip %s" % [vp, desk.panel.get_global_rect(), tr, m.hud.toast_over, strip.get_global_rect()])
		t.check(m.hud.toast_box.visible, "%s: the news is up" % vp)
		t.check(strip.visible == m.hud.toast_over, "%s: the strip is open while the news stands on the desk" % vp)
		var words := _words(desk.panel)
		for want: String in ["Diplomacy", desk.civs.none.text]:      # alone and nobody met: a title, a hint, Close, one line
			t.check(words.any(func(w): return w[0] == want), "%s: the desk shows '%s' (%d words)" % [vp, want, words.size()])
		for w: Array in words:
			t.check(not tr.intersects(w[1]), "%s: the news %s covers '%s' %s" % [vp, tr, w[0], w[1]])
		stood += int(m.hud.toast_over)
		m.hud.drop_toast(LONG)
		t.check(not strip.visible, "%s: the news ended: the strip is gone" % vp)
		desk.close()                     # freed later than the next game starts: an open desk would hold its news and goals
		m.get_parent().queue_free()
	t.check(stood > 0, "the news stood on the desk at some size")
	GameTheme.ui_scale = keep

## The words and buttons of `n` on screen, in their order in the tree, each with its place.
static func _places(n: Control) -> Array:
	var out := []
	for c in n.find_children("*", "Control", true, false):
		if (c is Label or c is Button) and c.is_visible_in_tree() and String(c.text) != "":
			out.append([String(c.text).left(24), (c as Control).get_global_rect().position.round()])
	return out

## A14: news that comes in while the desk is open moves nothing on it: no row under the pointer, no button.
func scene_test_a14_news_moves_nothing_on_the_desk(t) -> void:
	var keep: int = GameTheme.ui_scale
	var stood := 0
	for vp: Vector2i in SIZES + [Vector2i(1024, 768), Vector2i(393, 852), Vector2i(320, 568), Vector2i(568, 320)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_fill(m.sim.colony)
		if m.sim.civs != null:
			for cid in m.sim.civs.civ_ids():
				m.sim.players[0].trade.meet(m.sim, cid, "test")
		m.open_diplomacy()
		var desk = m.civ_desk
		for pg: String in ["civs", "form"]:
			if pg == "form":
				if desk.civs.offer_btn.is_visible_in_tree():
					desk.civs.offer_btn.pressed.emit()
				if not desk.civs.form.is_open():
					print("SAY a14 news %s: no agreement form here" % vp)
					continue
			m.hud.clear_news()
			for i in 5:
				desk.phone.due = desk.phone.on      # in the game the opened form says so itself, at the end of its frame
				_settle(m, [desk.root], true)
				desk._process(0.016)
				m.hud.clear_news()
				_sort(desk.root)
			m.hud._place_toast()
			_sort(desk.root)
			var was := _places(desk.panel)
			m.hud.toast(LONG)
			for i in 4:
				_settle(m, [desk.root], true)
				desk._process(0.016)
				_sort(desk.root)
			m.hud._place_toast()
			var now := _places(desk.panel)
			var tr: Rect2 = m.hud.toast_box.get_global_rect()
			var moved := []
			for i in mini(was.size(), now.size()):
				if was[i] != now[i]:
					moved.append("%s -> %s" % [was[i], now[i]])
			print("SAY a14 news %s %s: %d words, news %s over %s, moved %d %s" % [vp, pg, was.size(), tr, m.hud.toast_over, moved.size(), moved.slice(0, 3)])
			t.check(was.size() >= 3 and was.size() == now.size(), "%s %s: the same %d words, now %d" % [vp, pg, was.size(), now.size()])
			t.check(moved.is_empty(), "%s %s: the news moved %d words: %s" % [vp, pg, moved.size(), moved.slice(0, 3)])
			if m.hud.toast_over:
				stood += 1
				t.check(desk.panel.get_global_rect().encloses(tr), "%s %s: the news %s is on the desk" % [vp, pg, tr])
				for w: Array in _words(desk.panel):
					t.check(not tr.intersects(w[1]), "%s %s: the news %s covers '%s' %s" % [vp, pg, tr, w[0], w[1]])
			m.hud.drop_toast(LONG)
		desk.close()
		m.get_parent().queue_free()
	t.check(stood > 0, "the news stood on the desk at some size")
	GameTheme.ui_scale = keep

## Lane nits-2b: the strip is looked for once, not through the whole desk every frame the news stands there (renamed here,
## a second search would not find it).
func test_nits2_news_strip_is_looked_for_once(t) -> void:
	var h = load("res://ui/hud.gd").new()
	var desk := Control.new()
	var page := Control.new()
	desk.add_child(page)
	var strip := Control.new()
	strip.name = "NewsRoom"
	strip.visible = false
	page.add_child(strip)
	h._desk_room(desk, 10.0)
	t.check(strip.visible and strip.custom_minimum_size.y == 10.0, "the strip opens, 10 high (%s)" % strip.custom_minimum_size)
	strip.name = "Known"
	h._desk_room(desk, 20.0)
	t.check(strip.visible and strip.custom_minimum_size.y == 20.0, "the same strip again, 20 high (%s)" % strip.custom_minimum_size)
	h._desk_room(null, 0.0)
	t.check(not strip.visible, "no desk: the strip closes")
	desk.free()
	h.free()

## A14: on a phone, upright or on its side, the desk's Close is big enough for a thumb; on a computer it keeps its size.
func scene_test_a14_close_is_44_px_on_a_phone(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 568), Vector2i(568, 320), Vector2i(852, 393), Vector2i(1024, 768), Vector2i(1280, 720)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		m.open_diplomacy()
		var desk = m.civ_desk
		for i in 4:
			_settle(m, [desk.root], true)
			desk._process(0.016)
			_scaled(m)
			_sort(desk.root)
		var r: Rect2 = desk.close_btn.get_global_rect()
		print("SAY a14 close %s: %s on %s" % [vp, r, desk.panel.get_global_rect()])
		t.check(desk.panel.get_global_rect().encloses(r), "%s: Close %s is on the desk" % [vp, r])
		if mini(vp.x, vp.y) < 600:
			t.check(r.size.x >= 44.0 and r.size.y >= 44.0, "%s: Close is %s px, a thumb needs 44 x 44" % [vp, r.size])
			(m.get_parent() as SubViewport).size = Vector2i(1280, 720)
			for i in 4:
				_settle(m, [desk.root], true)
				desk._process(0.016)
				_scaled(m)
				_sort(desk.root)
			t.check(desk.close_btn.custom_minimum_size.y == 15.0 * GameTheme.ui_scale, "%s made wide: Close asks for %s" % [vp, desk.close_btn.custom_minimum_size])
		else:
			t.check(desk.close_btn.custom_minimum_size.y == 15.0 * GameTheme.ui_scale or vp.x == 1024, "%s: Close asks for %s" % [vp, desk.close_btn.custom_minimum_size])
		desk.close()
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

static func _layer(n: Node) -> int:
	while n != null and not (n is CanvasLayer):
		n = n.get_parent()
	return (n as CanvasLayer).layer if n != null else 0

## True when `a` is painted after (over) `b`: the higher layer, or later in the tree on the same layer.
static func _over(a: Node, b: Node) -> bool:
	return _layer(a) > _layer(b) or (_layer(a) == _layer(b) and a.is_greater_than(b))

## An open building card lies over the hero's Health, breath and Pack bars wherever they meet. A tall and wide card is
## forced, so they meet at every size; the bars keep their place and stay on without a card.
func scene_test_card_lies_over_the_hero_bars(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(568, 320), Vector2i(320, 568), Vector2i(393, 852), Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		var c = m.sim.colony
		var b: Dictionary = c._new_building("coal_generator", c.home.x + 6, c.home.y)
		c._add_building(b)
		c.debug_complete(int(b.id))
		_settle(m, [], true)
		var hp: Control = m.hud_survival.hp_bar
		var pk: Control = m.hud_colony.pack_box
		var card: Control = m.hud_colony.panel
		var at: Rect2 = hp.get_global_rect()
		var mid := vp.x / 2.0
		t.check(hp.is_visible_in_tree() and _inside(at, vp) and at.end.x <= mid and at.position.y > vp.y * 0.6, "%s: Health %s is left of the middle, low" % [vp, at])
		card.custom_minimum_size = Vector2(vp.x * 0.9, vp.y * 0.9)
		m.selected_id = int(b.id)
		m.hud_colony.show_building(m.sim, int(b.id))
		_settle(m, [], true)
		var r: Rect2 = card.get_global_rect()
		print("SAY card over bars %s: card %s health %s pack %s" % [vp, r, hp.get_global_rect(), pk.get_global_rect()])
		t.check(card.is_visible_in_tree() and r.intersects(hp.get_global_rect()), "%s: the card %s meets Health %s" % [vp, r, hp.get_global_rect()])
		t.check(hp.get_global_rect() == at, "%s: Health keeps its place: %s, was %s" % [vp, hp.get_global_rect(), at])
		for bar: Control in [hp, m.hud_survival.breath_bar, pk]:
			t.check(_over(card, bar), "%s: the card is drawn over %s" % [vp, bar])
		m.deselect()
		_settle(m, [], true)
		t.check(hp.is_visible_in_tree() and not card.visible, "%s: closed: Health is there" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

const ALL_SIZES := [Vector2i(568, 320), Vector2i(320, 568), Vector2i(393, 852), Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080)]

## Three squads of mine near home; the strip shows a button for each.
func _squads(t, m) -> void:
	var c = m.sim.colony
	for i in 3:
		MC.AS._apply_now(m.sim, [MC.CmdArmy.army_spawn(m.sim.tick, "militia", MC.AD.player_faction(0), posmod(c.home.x + 8 + i, Defs.WORLD_W), c.home.y, 5)])
	m.squad_chips.refresh()
	t.check(m.squad_chips.strip_rects().size() >= 3, "three squads, their buttons show: %s" % [m.squad_chips.strip_rects()])

## A16: on a phone the squad buttons lay on the last lines of Build mode's list ("Right-click / Esc: drop"). The list
## ends above them, also when a picked squad adds Hold / Stop / Retreat, and is as long as before without squads.
func scene_test_a16_build_list_ends_above_the_squad_buttons(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in ALL_SIZES:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_settle(m, [], true)
		m.build_mode.enter()
		var dock: Control = m.build_mode.dock
		var chips = m.squad_chips
		var full := 0.0
		for step in ["no squads", "squads", "one picked", "hidden"]:
			if step == "squads":
				_squads(t, m)
			elif step == "one picked":
				chips.set_selection([int(chips._ids[0])])
			_settle(m, [dock], true)
			chips.shown = step != "hidden"   # after the frames: main shows the strip again in every frame
			for i in 2:                      # the strip and the list as the next half seconds have them
				chips.refresh()
				_sort(chips.root)
				m.build_mode.camera_px(Vector2.ZERO, 1.0)
				_sort(dock)
			var d: Rect2 = dock.get_global_rect()
			var strip: Array[Rect2] = chips.strip_rects()
			print("SAY a16 list and squad buttons %s %s: list %s window %s buttons %s" % [vp, step, d, dock.scroll.size, strip])
			t.check(_inside(d, vp), "%s %s: the list %s is on screen" % [vp, step, d])
			for r in strip:
				t.check(not d.intersects(r), "%s %s: the list %s and a squad button %s" % [vp, step, d, r])
			t.check(strip.is_empty() == (step in ["no squads", "hidden"]), "%s %s: the squad buttons are up only with squads: %s" % [vp, step, strip])
			if step == "no squads":
				full = d.end.y
			elif step == "hidden":
				t.check(d.end.y == full, "%s: no buttons: the list is as long as before: %s, was %s" % [vp, d.end.y, full])
			t.check(dock.scroll.size.y >= 26.0 * GameTheme.ui_scale, "%s %s: a row fits in the list's window %s" % [vp, step, dock.scroll.size])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## An open building card lies over the squad buttons too; without a card they are there as before.
func scene_test_card_lies_over_the_squad_buttons(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in ALL_SIZES:
		var m = _main_at(t, vp)
		_squads(t, m)
		var card: Control = m.hud_colony.panel
		t.check(m.squad_chips.root.is_visible_in_tree() and _over(card, m.squad_chips._chips[0]), "%s: the card is drawn over the squad buttons" % vp)
		m.hud_hidden = true
		m._process(0.3)
		t.check(m.squad_chips.strip_rects().is_empty(), "%s: F1 hides them" % vp)
		m.hud_hidden = false
		m._process(0.3)
		m.squad_chips.refresh()
		t.check(m.squad_chips.strip_rects().size() >= 3, "%s: and brings them back" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The M map with a squad and a building panel open: the ARMY panel stands under the building panel when it fits there,
## else beside it, and never on the resource box, the STORAGE FULL banner or the map's key card.
func scene_test_ui_left_army_panel_beside_building_panel(t) -> void:
	for vp: Vector2i in SIZES:
		var rig: Array = MC.new()._rig(t, 2)
		var m = rig[0]
		rig[2].size = vp
		_scaled(m)
		m.map_view.update_frame(0.016)
		m.squad_chips.refresh()
		var amp = m.army_overlay.panel
		_settle(m)
		amp.refresh()
		var alone := Rect2(amp.global_position, amp.size)
		t.check(amp.visible and alone.has_area(), "%s: the ARMY panel is up" % vp)
		t.check(absf(alone.end.x - (vp.x - 6.0 * GameTheme.ui_scale)) <= 1.0, "%s: alone it stands at the right edge %s" % [vp, alone])
		var b: Dictionary = MC._barracks(rig)
		var box: Control = m.hud_colony.panel
		var least := box.custom_minimum_size
		var had = rig[1].colony.stock.duplicate()   # the rig's storage is over full
		for full in [false, true]:
			for i in had.size():
				rig[1].colony.stock[i] = had[i] if full else 0
			for tall in [false, true]:   # tall: a building panel that leaves no room under it
				box.custom_minimum_size = Vector2(least.x, vp.y * 0.72) if tall else least
				m.hud_colony.show_building(rig[1], int(b.id))
				_settle(m)
				m.hud_colony.show_building(rig[1], int(b.id))
				m.hud_colony._place_panel()
				m.hud_survival._place_banner(true)
				amp.refresh()
				var tag := "%s full %s tall %s" % [vp, full, tall]
				var bp: Rect2 = box.get_global_rect()
				var ar := Rect2(amp.global_position, amp.size)
				var res: Rect2 = m.hud_colony.top_rect()
				var bn: Rect2 = m.hud_survival.banner_rect()
				var keys = m.map_view.find_child("MapKeys", true, false)
				print("SAY ui-left army %s: building %s alone %s now %s resources %s banner %s" % [tag, bp, alone, ar, res, bn])
				t.check(box.visible and bp.has_area(), "%s: the building panel is open" % tag)
				t.check(alone.intersects(bp), "%s: they want the same place" % tag)
				t.check(not ar.intersects(bp) and _inside(ar, vp), "%s: ARMY %s and the building panel %s" % [tag, ar, bp])
				t.check(res.has_area() and not ar.intersects(res), "%s: ARMY %s and the resource box %s" % [tag, ar, res])
				t.check(bn.has_area() == full and not ar.intersects(bn), "%s: ARMY %s and the banner %s" % [tag, ar, bn])
				if keys is Control and keys.is_visible_in_tree():
					t.check(not ar.intersects(keys.get_global_rect()), "%s: ARMY %s and the key card %s" % [tag, ar, keys.get_global_rect()])
				if tall:
					t.check(ar.end.x <= bp.position.x, "%s: no room below: ARMY %s stands left of %s" % [tag, ar, bp])
				# a click still lands on the row it shows: every hit box is inside the moved panel
				for h in amp._hits:
					t.check(Rect2(Vector2.ZERO, amp.size).grow(1).encloses(h[0]), "%s: hit box %s outside the panel" % [tag, h])
		box.custom_minimum_size = least
		m.hud_colony.panel.visible = false
		_settle(m)
		m.hud_colony.panel.visible = false
		amp.refresh()
		t.check(absf(amp.global_position.x - alone.position.x) <= 1.0, "%s: closed again: back at the right edge" % vp)
		MC.new()._done(rig)
	GameTheme.ui_scale = 1

## The host's Players window with one guest: short and long names, every host button.
func scene_test_ui_left_players_window_fits(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		for nm in ["Alice", "Maximiliano Wuhl"]:
			var sv := PC._viewport(t, vp)
			var f := PC.FakeHost.new()
			f.list = [PC._p(0, "Hosty", -1, true, true), PC._p(1, nm, 523)]
			var p = PlayersPanel.new()
			sv.add_child(p)
			PC._scale(p)
			p.open(f)
			PC._layout(p.root)
			var r: Rect2 = p.panel.get_global_rect()
			print("SAY ui-left players %s %s: %s, least width %s" % [vp, nm, r, p.panel.get_combined_minimum_size()])
			t.check(_inside(r, vp), "%s %s: the window %s is on screen" % [vp, nm, r])
			for pid in p.rows:
				var end := -1.0
				for c in p.rows[pid].get_children():
					if c is Control and c.visible and c.size.x > 0:
						t.check(c.get_global_rect().position.x >= end - 0.5, "%s %s: %s stands on its neighbour" % [vp, nm, c.name])
						end = c.get_global_rect().end.x
				t.check(end <= r.end.x + 0.5, "%s %s: row %d ends inside the window (%.0f, %.0f)" % [vp, nm, pid, end, r.end.x])
			PC._done(sv, keep)
	GameTheme.ui_scale = keep

## The land of an AI civ is drawn in that civ's own colour, not in white.
func scene_test_ui_left_civ_borders_have_their_colour(t) -> void:
	var s = WV._game()
	var bl = BorderLayer.new()
	bl._origin = Vector2.ZERO
	var seen := {}
	for sid in s.civs.sets.keys():
		var st: Dictionary = s.civs.sets[sid]
		var cid := int(st.civ)
		if seen.has(cid) or seen.size() >= 4:
			continue
		var r := int(st.r)
		WV._hero_to(s, int(st.x) + r - 2, int(st.y))        # just inside the edge, so a piece of it is explored
		bl._rebuild(s, 0, float(st.x), Rect2(int(st.x) - r - 3, int(st.y) - r - 3, 2 * r + 7, 2 * r + 7))
		var want: int = CD.STYLES[int(s.civs.civs[cid].style)].map
		var hit := 0
		var white := 0
		for c: Color in bl._cols:
			hit += int(c.to_rgba32() >> 8 == want)
			white += int(c.to_rgba32() >> 8 == 0xffffff)
		t.check(hit > 0 and white == 0, "civ %d: %d of %d border pieces in its colour %06x, %d white" % [cid, hit, bl._cols.size(), want, white])
		seen[cid] = "%06x" % want
	print("SAY ui-left civ border colours %s" % seen)
	t.check(seen.size() >= 2, "at least two civs looked at")
	bl.free()

## nits-1224 (look-1223 #14): the "Placed" tip stands beside the building just placed and off the map's labels, and the
## land's own note does not show on top of it; with a building in hand over free land the note is back, off both.
func scene_test_ui_left_placed_tip_covers_nothing(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		m.build_mode.enter()
		m.set_hand("campfire")
		_settle(m)
		var free: Array = []
		var h: Vector2i = m.sim.hero_tile()
		for dy in range(-5, 6):
			for dx in range(-8, 9):
				var q := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if m.my_placement_error("campfire", q.x, q.y, -1) == "":
					free.append(q)
		t.check(free.size() >= 2, "%s: free tiles by the hero: %d" % [vp, free.size()])
		if free.size() < 2:
			m.get_parent().queue_free()
			continue
		var p: Vector2i = free[free.size() / 2]
		m.mouse_override = m.tile_to_screen(p)
		m._process(0.016)
		t.check(m.try_place(), "%s: the campfire is placed at %s" % [vp, p])
		for i in 600:
			if m.building_at(p) != 0:
				break
			m.sim.step()
		m.wp_markers.set_process(false)
		m.wp_markers.canvas.visible = true
		m.wp_markers._marks.clear()
		m._process(0.016)
		var tip: Control = m.hud_colony._tip_box
		t.check(tip.visible and m.hud_colony.tip.text.begins_with("Placed"), "%s: the tip says '%s'" % [vp, m.hud_colony.tip.text])
		# a label right where the tip stood
		var was: Rect2 = tip.get_global_rect()
		m.wp_markers._marks.assign([Rect2(was.get_center() - Vector2(20, 6), Vector2(40, 12))])
		m._process(0.016)
		var tr: Rect2 = tip.get_global_rect()
		var px: float = Defs.TILE_PX * m.zoom
		var br := Rect2(m.tile_to_screen(p) - Vector2(px, px) * 0.5, Vector2(m.hand_size()) * px)
		print("SAY ui-left placed %s: building %s label %s tip %s, before %s" % [vp, br, m.wp_markers._marks[0], tr, was])
		t.check(_inside(tr, vp) and not tr.intersects(br), "%s: the tip %s and the building %s" % [vp, tr, br])
		t.check(not tr.intersects(m.wp_markers._marks[0]), "%s: the tip %s and the label %s" % [vp, tr, m.wp_markers._marks[0]])
		var bl = m.border_layer
		bl._update_hover(m.sim, m.me, 0.3)
		t.check(bl.hover_text() == "", "%s: no land note over the thing just placed: '%s'" % [vp, bl.hover_text()])
		# another free tile: the ghost and the land note show, apart from each other and from a label at the note's spot
		var other := p
		for q: Vector2i in free:
			if m.my_placement_error("campfire", q.x, q.y, -1) == "":
				other = q
		m.mouse_override = m.tile_to_screen(other)
		m.wp_markers._marks.clear()
		m._process(0.016)
		bl._update_hover(m.sim, m.me, 0.3)
		t.check(bl.hover_text() == "Your land", "%s: a building in hand over my land: '%s'" % [vp, bl.hover_text()])
		var note: Rect2 = bl.hover_rect()
		m.wp_markers._marks.assign([Rect2(note.get_center() - Vector2(20, 6), Vector2(40, 12))])
		m._process(0.016)
		bl._update_hover(m.sim, m.me, 0.3)
		note = bl.hover_rect()
		t.check(not note.intersects(m.wp_markers._marks[0]) and not note.intersects(tip.get_global_rect()),
			"%s: the land note %s, the label %s, the tip %s" % [vp, note, m.wp_markers._marks[0], tip.get_global_rect()])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## nits-1224 (look-1223 #14): a waypoint pinned at the screen edge behind the goal cards moves out with its words.
func scene_test_ui_left_edge_pin_clear_of_goal_cards(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		m.get_node("Alerts").poll()
		var goals = m.get_node("GoalCards")
		_settle(m, [goals.root])
		goals.refresh()
		var gr: Rect2 = goals.placed
		t.check(gr.has_area(), "%s: the goal cards show" % vp)
		var mk = m.wp_markers
		mk._process(0.016)
		if not mk.has_method("off_card"):
			t.check(false, "%s: edge pins do not know the goal cards" % vp)
			m.get_parent().queue_free()
			continue
		t.check(mk._k_goals == gr, "%s: the markers know the cards %s (%s)" % [vp, gr, mk._k_goals])
		var safe: Rect2 = mk._safe_rect(Vector2(vp))
		var k := float(GameTheme.ui_scale)
		var pad := gr.grow_individual(50 * k, 30 * k, 50 * k, 30 * k)
		var n := 0
		for i in 60:
			var at := Vector2(safe.position.x, lerpf(safe.position.y, safe.end.y, i / 59.0))
			var q: Vector2 = mk.off_card(at, pad, safe, Rect2())
			n += int(pad.has_point(at))
			t.check(not Rect2(q - Vector2(49 * k, 29 * k), Vector2(98 * k, 58 * k)).intersects(gr), "%s: the pin at %s goes to %s, the cards %s" % [vp, at, q, gr])
			t.check(q == at or pad.has_point(at), "%s: a pin clear of the cards stays (%s, %s)" % [vp, at, q])
			t.check(q == q.clamp(safe.position, safe.end), "%s: the pin stays in the free part of the screen: %s" % [vp, q])
		print("SAY ui-left goal pins %s: cards %s safe %s, %d of 60 edge spots were behind them" % [vp, gr, safe, n])
		t.check(n > 0, "%s: some edge spots were behind the cards" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## nits-1224 (look-1223 #23): long news with the desk open in multiplayer keeps a normal wide shape, off the minimap,
## the Letters button and the players chip.
func scene_test_ui_left_long_news_stays_wide(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		var hud = m.hud
		hud.set_letters_button(LettersButton.new())
		hud.players_chip.show_roster([{"pid": 0, "name": "Owen", "online": true, "color": 0}, {"pid": 1, "name": "Mia", "online": true, "color": 1}])
		hud.players_chip.visible = true
		hud.letters_button.visible = true
		m.open_diplomacy()
		_scaled(m)
		var desk = m.civ_desk
		for msg in [LONG, "No road can be found from here to there. Try a point nearer to your town, or build a bridge first."]:
			hud.toast(msg)
			hud._toast_until = Time.get_ticks_msec() + 600000     # a slow test machine must not time it out
			_settle(m, [desk.root, hud.toast_box], true)          # on the desk the box hangs in its own layer
			desk._process(0.016)
			_sort(desk.root)
			hud.players_chip.visible = true
			hud.letters_button.visible = true
			hud._place_chip()
			hud._place_toast()
			_sort(hud.toast_box)
			hud._place_toast()
			var tr: Rect2 = hud.toast_box.get_global_rect()
			print("SAY ui-left wide news %s: toast %s shown %s view %s scale %d label %s over %s, desk %s, letters %s, chip %s, sides %s" % [vp, tr, hud.toast_box.visible,
				hud._view(), GameTheme.ui_scale, hud._toast_label.get_combined_minimum_size(), hud.toast_over,
				desk.panel.get_global_rect(), hud.letters_button.get_global_rect(), hud.players_chip.get_global_rect(), m.hud_colony.side_rects()])
			t.check(GameTheme.ui_scale == GameTheme.scale_for(Vector2(vp)), "%s: placed at the scale of this screen, not %d" % [vp, GameTheme.ui_scale])
			t.check(hud.toast_box.visible and _inside(tr, vp), "%s: the news is on screen %s" % [vp, tr])
			t.check(tr.size.x >= tr.size.y * 2.0, "%s: the news is wide, not a tall strip: %s" % [vp, tr])
			for c: Control in [hud.letters_button, hud.players_chip]:
				t.check(c.is_visible_in_tree() and not tr.intersects(c.get_global_rect()), "%s: the news %s and %s %s" % [vp, tr, c.name, c.get_global_rect()])
			for r: Rect2 in m.hud_colony.side_rects():
				t.check(not tr.intersects(r), "%s: the news %s and the right column %s" % [vp, tr, r])
		desk.close()
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## v032-join: one-line news on the desk on a phone: the narrow width tried beside the desk stayed on the label, so its
## first words hung out of the bubble on the left ("You met Telen").
func scene_test_ui_left_short_news_words_in_their_box(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(568, 320), Vector2i(320, 568), Vector2i(1280, 720)]:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		var hud = m.hud
		var l: Label = hud._toast_label
		m.open_diplomacy()
		_scaled(m)
		for msg in ["You met Telen: test.", "You met Veivre: your explorers reached their land."]:
			hud.toast(msg)
			hud._toast_until = Time.get_ticks_msec() + 600000     # a slow test machine must not time it out
			_settle(m, [m.civ_desk.root, hud.toast_box], true)
			hud._place_toast()
			var need := l.get_combined_minimum_size().x
			print("SAY ui-left short news %s: label %s needs %s box %s over %s" % [vp, l.get_global_rect(), need, hud.toast_box.get_global_rect(), hud.toast_over])
			t.check(hud.toast_box.visible and need > 0.0 and l.size.x >= need, "%s: the label is as wide as its words (%s, %s): %s" % [vp, l.size.x, need, msg])
		var k := float(GameTheme.ui_scale)
		hud._fit_toast_width(60.0 * k, k)
		t.check(l.custom_minimum_size.x > 0.0, "%s: the trial wraps" % vp)
		hud._fit_toast_width(4000.0 * k, k)
		t.check(l.size.x >= l.get_combined_minimum_size().x, "%s: back on one line the label is as wide as its words (%s, %s)" % [vp, l.size.x, l.get_combined_minimum_size().x])
		m.civ_desk.close()
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- Lane own-levers: the Home pin lay over "Your land" ---------------------------------------------------------------

func test_land_note_keeps_off_the_pins(t) -> void:
	var was := GameTheme.ui_scale
	GameTheme.ui_scale = 2
	var view := Vector2(1280, 720)
	var sz := Vector2(120, 30)
	var pin := Rect2(560, 300, 60, 40)
	var name := Rect2(550, 270, 80, 28)
	t.check(BorderLayer._off_marks(Vector2(20, 20), sz, view, [pin, name]) == Vector2(20, 20), "no pin there: the note stays")
	var p: Vector2 = BorderLayer._off_marks(Vector2(540, 310), sz, view, [pin, name])
	t.check(p.y < 270.0 - sz.y and p.x == 540.0, "above the pin and its name (%s)" % p)
	var top := Rect2(560, 10, 60, 40)
	p = BorderLayer._off_marks(Vector2(540, 20), sz, view, [top])
	t.check(p.y > top.end.y, "no room above: under it (%s)" % p)
	GameTheme.ui_scale = was

## In Build mode over my own land, with a pin just where the note would go. Red without _off_marks in _update_hover.
func scene_test_your_land_is_not_under_the_home_pin(t) -> void:
	var was := GameTheme.ui_scale
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	var m = Rig.main_at(t, "landnote", Vector2i(1280, 720), s)
	Rig.build_mode(t, m)
	var bl = m.border_layer
	bl.mouse_local = Vector2(640, 380)
	Rig.frames(m, 20)
	t.check(bl.hover_text() == "Your land", "the note shows (%s)" % bl.hover_text())
	var free: Rect2 = bl.hover_rect()
	var pin := Rect2(free.get_center() - Vector2(20, 5), Vector2(40, 40))
	m.wp_markers.canvas.visible = true
	m.wp_markers._marks.assign([pin])           # headless draws nothing: the pin is put where the note stands
	Rig.frames(m, 20)
	t.check(bl.hover_shown() and not bl.hover_rect().intersects(pin), "the note went clear of the pin (%s, %s)" % [bl.hover_rect(), pin])
	t.check(bl.hover_rect().get_center().distance_to(free.get_center()) < 160.0, "and stayed near the mouse (%s, was %s)" % [bl.hover_rect(), free])
	Rig.done(m)
	GameTheme.ui_scale = was
