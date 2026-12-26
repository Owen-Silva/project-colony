extends RefCounted
## Lane phone-hud: what lies on what in a phone-shaped window. The small map and the crew / zone bars, "Your first
## steps" beside the open build list, the PAUSED line and the squad buttons, news on the full pages.

const GameTheme = preload("res://ui/game_theme.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const UL = preload("res://tests/test_ui_left.gd")
const EconFake = preload("res://tools/econ_ui_fake.gd")
const EconScreenT = preload("res://ui/econ/econ_screen.gd")
const GameHud = preload("res://ui/hud.gd")

const SMALL := [Vector2i(320, 568), Vector2i(393, 852), Vector2i(568, 320)]
const WIDE := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080)]

var ul := UL.new()

func _view_of(vp: Vector2i) -> Rect2:
	return Rect2(Vector2.ZERO, Vector2(vp))

## The game with its goal cards made (the first look at the alerts makes them) and the help card closed.
func _game(t, vp: Vector2i):
	var m = ul._main_at(t, vp)
	m.hud_survival.close_help()
	m.get_node("Alerts").poll()
	t.check(m.get_node_or_null("GoalCards") != null, "%s: the goal cards are made" % vp)
	return m

## Settled at this window's own text size, with the crew bar and the goal cards laid out too.
func _calm(m) -> void:
	var more: Array = [m.get_node("GoalCards").root, m.command.ui.get_child(0) if m.command.ui.get_child_count() > 0 else m.hud.root]
	for i in 2:
		ul._settle(m, more, true)
		m.command._place_sig = []
		m.command._sync_ui()
	for i in 2:
		m._process(0.016)

# ---- item 1 ----

## Every button of the bar takes a real click at its middle, and the small map is on none of them (a click goes through
## the map, so the click alone would not show it).
func _bar(t, m, vp: Vector2i, bar: Dictionary, what: String) -> void:
	var hit := {}
	for kind in bar:
		var b: Button = bar[kind]
		b.button_down.connect(func(): hit[kind] = int(hit.get(kind, 0)) + 1)
	for kind in bar:
		var b: Button = bar[kind]
		if what == "zones" and not m.command.zone_card.visible:
			m.command._arm(kind)
		_calm(m)
		if not b.is_visible_in_tree():
			continue
		var r: Rect2 = b.get_global_rect()
		var map: Rect2 = m.minimap.get_global_rect() if m.minimap.is_visible_in_tree() else Rect2()
		t.check(_view_of(vp).encloses(r), "%s %s: %s %s is on the screen" % [vp, what, kind, r])
		t.check(not map.intersects(r), "%s %s: the small map %s lies on %s %s" % [vp, what, map, kind, r])
		Rig.click_at(m.get_viewport(), r.get_center())
		t.check(int(hit.get(kind, 0)) == 1, "%s %s: a click on %s %s reaches it (%d)" % [vp, what, kind, r, int(hit.get(kind, 0))])

func scene_test_phone_hud_small_map_gives_way_to_the_bars(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SMALL + WIDE:
		var m = _game(t, vp)
		var why: String = Sandbox.charter(m.sim)
		t.check(why == "", "%s: chartered (%s)" % [vp, why])
		_calm(m)
		var was: Rect2 = m.minimap.get_global_rect()
		var was_up: bool = m.minimap.is_visible_in_tree()
		m.command.enter()
		m.command._check_district()
		_calm(m)
		_calm(m)
		var map: Rect2 = m.minimap.get_global_rect()
		var tools: Rect2 = m.command.tools_rect()
		print("SAY phone-hud map %s: before %s (%s), bar %s, map now %s (%s)" % [vp, was, was_up, tools, map, m.minimap.is_visible_in_tree()])
		t.check(m.command.card.is_visible_in_tree() and tools.has_area(), "%s: the crew bar is up" % vp)
		if vp in WIDE:
			t.check(map == was and m.minimap.is_visible_in_tree() == was_up, "%s: the map stays where it was: %s, now %s" % [vp, was, map])
		_bar(t, m, vp, m.command.buttons, "crew")
		m.command._arm("")
		_calm(m)
		m.command._arm(m.command.zone_buttons.keys()[0])
		_calm(m)
		t.check(m.command.zone_card.is_visible_in_tree(), "%s: the zone bar is up" % vp)
		map = m.minimap.get_global_rect()
		print("SAY phone-hud map %s zones: bars %s %s, map %s (%s)" % [vp, m.command.card.get_global_rect(), m.command.zone_card.get_global_rect(), map, m.minimap.is_visible_in_tree()])
		if m.minimap.is_visible_in_tree():
			t.check(_view_of(vp).encloses(map), "%s: the map %s is on the screen" % [vp, map])
			t.check(not map.intersects(m.command.tools_rect()), "%s: map %s, bars %s" % [vp, map, m.command.tools_rect()])
			var under: Array = m.hud_colony.bottom_rects() + [m.hud_colony.menu_bar_rect()]
			for r: Rect2 in under:
				t.check(not map.intersects(r), "%s: the map %s came down on %s" % [vp, map, r])
		if vp in WIDE:
			t.check(map == was, "%s zones: the map stays where it was: %s, now %s" % [vp, was, map])
		_bar(t, m, vp, m.command.zone_buttons, "zones")
		m.command.leave(true)
		_calm(m)
		t.check(m.minimap.get_global_rect() == was and m.minimap.is_visible_in_tree() == was_up,
			"%s: the bars went, the map is back: %s, now %s (%s)" % [vp, was, m.minimap.get_global_rect(), m.minimap.is_visible_in_tree()])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# ---- item 3 ----

## Every size, first with the town's goals, then with the charter signed.
func _steps_worlds() -> Array:
	var out := []
	for vp: Vector2i in SMALL + WIDE:
		out.append([vp, false])
		out.append([vp, true])
	return out

func scene_test_phone_hud_first_steps_stay_on_the_screen_beside_build(t) -> void:
	var keep: int = GameTheme.ui_scale
	var seen := 0
	var short := 0
	for at: Array in _steps_worlds():
		var vp: Vector2i = at[0]
		var m = _game(t, vp)
		var goals = m.get_node("GoalCards")
		if at[1]:                            # a signed charter: "Your first steps", short enough for the room beside BUILD
			Sandbox.charter(m.sim)
			m.sim.step()
		for i in 3:                          # settled the same way as at the end
			_calm(m)
			goals.refresh()
			goals._place()
		if at[1]:
			t.check(goals.first_rows.size() == 3, "%s: the first steps are there (%s)" % [vp, goals.first_rows])
			short += int(goals.shown == "first")
		var was: String = goals.shown
		var was_at: Rect2 = goals.placed
		m.build_mode.enter()
		for i in 3:
			m.build_mode.camera_px(Vector2.ZERO, 1.0)
			UL._sort(m.build_mode.dock)
			_calm(m)
			goals.refresh()
			goals._place()
		var dock: Rect2 = m.build_mode.dock.get_global_rect()
		var node: Control = goals.wait_btn if goals.shown == "wait" else goals.col
		var r: Rect2 = node.get_global_rect()
		print("SAY phone-hud steps %s%s: '%s' %s, with BUILD %s: '%s' %s" % [vp, " charter" if at[1] else "", was, was_at, dock, goals.shown, r])
		t.check(dock.has_area(), "%s: BUILD is open" % vp)
		seen += int(was != "")
		if goals.shown != "":
			t.check(node.is_visible_in_tree() and _view_of(vp).encloses(r), "%s: '%s' %s is on the screen" % [vp, goals.shown, r])
			t.check(not r.intersects(dock), "%s: '%s' %s is off the build list %s" % [vp, goals.shown, r, dock])
		m.build_mode.leave(true)
		for i in 3:
			_calm(m)
			goals.refresh()
			goals._place()
		t.check(goals.shown == was and (was == "" or goals.placed == was_at), "%s: BUILD closed: '%s' %s again, now '%s' %s" % [vp, was, was_at, goals.shown, goals.placed])
		m.get_parent().queue_free()
	t.check(seen >= 4, "the steps or their button were up at %d sizes" % seen)
	t.check(short >= 1, "the short card with the first steps alone was up at %d sizes" % short)
	GameTheme.ui_scale = keep

# ---- item 4 ----

func scene_test_phone_hud_paused_line_clear_of_the_squad_buttons(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SMALL + WIDE:
		var m = _game(t, vp)
		_calm(m)
		ul._squads(t, m)
		# Three squads and Hold / Stop / Retreat end just where the line begins at 568x320; with a fourth they lay on it.
		for step in ["squads", "one picked", "four", "four, one picked", "none"]:
			if step == "four":
				var c = m.sim.colony
				UL.MC.AS._apply_now(m.sim, [UL.MC.CmdArmy.army_spawn(m.sim.tick, "militia", UL.MC.AD.player_faction(0), posmod(c.home.x + 12, UL.Defs.WORLD_W), c.home.y, 5)])
				m.squad_chips.refresh()
			m.squad_chips.set_selection([m.squad_chips._ids[0]] if step.ends_with("one picked") else [])
			m.squad_chips.refresh()
			_calm(m)
			m.squad_chips.refresh()
			# The game hears the row's sort_children signal; the sort by hand here sends none. The picture run
			# (tools/qa/cloud_phone_hud.sh) checks the same line in real frames.
			if m.has_method("_small_window_moved"):
				m._small_window_moved()
			_calm(m)
			var line: Label = m.hud.status_label
			var r: Rect2 = line.get_global_rect()
			var strips: Array = m.squad_chips.strip_rects()
			t.check(strips.size() == {"squads": 3, "one picked": 6, "four, one picked": 7}.get(step, 4), "%s %s: %d squad buttons" % [vp, step, strips.size()])
			print("SAY phone-hud paused %s %s: '%s' %s (%s), strip %s, map %s, moved to %s (due %s, own spot %s), resource box %s, steps %s" % [vp, step, line.text, r, line.is_visible_in_tree(), strips, m.minimap.get_global_rect(),
				m.get("_badge_at"), m.get("_spots_due"), m.hud_colony.status_spot(), m.hud_colony.top_rect(), m.get_node("GoalCards").placed])
			t.check(line.is_visible_in_tree() and line.text.contains("PAUSED"), "%s %s: the line says PAUSED: '%s'" % [vp, step, line.text])
			t.check(_view_of(vp).encloses(r), "%s %s: the line %s is on the screen" % [vp, step, r])
			for s: Rect2 in strips:
				t.check(not r.intersects(s), "%s %s: '%s' %s lies on a squad button %s" % [vp, step, line.text, r, s])
			if m.minimap.is_visible_in_tree():
				t.check(not r.intersects(m.minimap.get_global_rect()), "%s %s: the line %s on the map" % [vp, step, r])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# ---- item 5 ----

## name -> [screen, open]
func _pages(m) -> Array:
	var s = m.sim
	return [
		["Overview", m.overview, func(): m.overview.open(s)],
		["People", m.cit_ui.people, func(): m.cit_ui.people.open()],
		["Research", m.tech_screen, func(): m.tech_screen.open(s)],
		["Government", m.cit_ui.gov, func(): m.cit_ui.gov.open()],
		["Economy", m.econ_screen, func(): m.econ_screen.use_fake(EconFake.make(EconFake.SCENARIOS[0])); m.econ_screen.open(s)],
		["Trade", m.trade_screen, func(): m.trade_screen.open(s)],
		["Army", m.army_screen, func(): m.army_screen.open(s)],
	]

func _page_calm(m, scr) -> void:
	for i in 4:
		ul._settle(m, [scr.root], true)
		if scr.has_method("_process"):
			scr._process(0.016)
		UL._refit(scr)
		UL._sort(scr.root)
	m.hud._place_toast()
	UL._sort(scr.root)

## News that comes in while a full page is open covers none of its words and moves none of them.
func scene_test_phone_hud_news_covers_no_words_on_a_full_page(t) -> void:
	var keep: int = GameTheme.ui_scale
	var stood := 0
	for vp: Vector2i in SMALL + WIDE:
		var m = _game(t, vp)
		ul._squads(t, m)
		_calm(m)
		for pg: Array in _pages(m):
			var scr = pg[1]
			(pg[2] as Callable).call()
			m.hud.clear_news()
			_page_calm(m, scr)
			for news: String in [UL.SHORT, UL.LONG]:
				m.hud.clear_news()
				_page_calm(m, scr)
				var was: Array = ul._places(scr.panel)
				m.hud.toast(news, [], 600000)
				_page_calm(m, scr)
				var now: Array = ul._places(scr.panel)
				var tr: Rect2 = m.hud.toast_box.get_global_rect()
				var covers := []
				if m.hud.toast_box.is_visible_in_tree():
					for w: Array in ul._words(scr.panel):
						if tr.intersects(w[1]):
							covers.append(String(w[0]).left(20))
				var moved := []
				for i in mini(was.size(), now.size()):
					if was[i] != now[i]:
						moved.append("%s -> %s" % [was[i], now[i]])
				stood += int(m.hud.toast_over)
				var who := "%s %s %s" % [vp, pg[0], "long" if news == UL.LONG else "short"]
				print("SAY phone-hud news %s: page %s, %s news %s up %s over %s, %d words, covers %d %s, moved %d %s" % [who, scr.panel.get_global_rect(), "FAULT" if not covers.is_empty() else "clear", tr,
					m.hud.toast_box.is_visible_in_tree(), m.hud.toast_over, was.size(), covers.size(), covers.slice(0, 4), moved.size(), moved.slice(0, 2)])
				t.check(scr.is_open() and was.size() >= 3 and was.size() == now.size(), "%s: open, the same %d words, now %d" % [who, was.size(), now.size()])
				t.check(m.hud.toast_box.is_visible_in_tree(), "%s: the news is up" % who)
				t.check(_view_of(vp).encloses(tr), "%s: the news %s is on the screen" % [who, tr])
				t.check(covers.is_empty(), "%s: the news %s covers %d words: %s" % [who, tr, covers.size(), covers.slice(0, 5)])
				t.check(moved.is_empty(), "%s: the news moved %d words: %s" % [who, moved.size(), moved.slice(0, 3)])
				m.hud.drop_toast(news)
			_page_calm(m, scr)
			scr.close()
		m.get_parent().queue_free()
	t.check(stood > 0, "the news stood on a page at some size")
	GameTheme.ui_scale = keep

# ---- small-6: the card "Kaekhe's army has landed ..." and the big windows ----

func _army_up(m) -> Control:
	var box = m.hud.army_banner
	for c in box.col.get_children():
		box.col.remove_child(c)
		c.queue_free()
	box._row(m.sim, 0, 1, "Kaekhe's army has landed 217 tiles away: 11 soldiers")
	var home: Vector2i = m.sim.colony.home     # no army is there: the button answers with Home
	(box.find_child("Show", true, false) as Button).pressed.connect(func(): box.show_army.emit(home.x, home.y))
	return box

func _army_calm(m, box, more: Array = []) -> void:
	for i in 4:
		UL._scaled(m)
		ul._settle(m, more + [box], true)
		if m.civ_desk != null:
			m.civ_desk._process(0.016)
			UL._sort(m.civ_desk.root)
		m.hud.place_banner(box)
		UL._sort(box)
		m.hud._place_toast()

func scene_test_small6_army_card_and_the_desk(t) -> void:
	var keep: int = GameTheme.ui_scale
	var stood := 0
	for vp: Vector2i in SMALL + WIDE:
		var m = _game(t, vp)
		var box := _army_up(m)
		_army_calm(m, box)
		var own: Rect2 = box.get_global_rect()
		var hit := [0]
		(box.find_child("Show", true, false) as Button).button_down.connect(func(): hit[0] += 1)
		t.check(box.visible and _view_of(vp).encloses(own), "%s: no desk, the card %s is up" % [vp, own])
		m.open_diplomacy()
		var desk = m.civ_desk
		_army_calm(m, box, [desk.root])
		for step: String in ["card", "card and news", "news gone"]:
			if step == "card and news":
				m.hud.toast(UL.LONG, [], 600000)
			elif step == "news gone":
				m.hud.drop_toast(UL.LONG)
			_army_calm(m, box, [desk.root])
			var r: Rect2 = box.get_global_rect()
			var dr: Rect2 = desk.panel.get_global_rect()
			var who := "%s %s" % [vp, step]
			var over: bool = r.intersects(dr)
			stood += int(over)
			print("SAY small6 card %s: own %s, now %s, desk %s, over it %s, layers %d %d" % [who, own, r, dr, over, m.hud._layer_of(box), m.hud._layer_of(desk.panel)])
			t.check(box.is_visible_in_tree() and _view_of(vp).encloses(r), "%s: the card %s is wholly on the screen" % [who, r])
			t.check(not over or m.hud._layer_of(box) > m.hud._layer_of(desk.panel), "%s: the desk %s lies over the card %s" % [who, dr, r])
			for w: Array in UL._words(desk.panel):
				t.check(not r.intersects(w[1]), "%s: the card %s covers '%s' %s" % [who, r, w[0], w[1]])
			if m.hud.toast_box.is_visible_in_tree():
				var tr: Rect2 = m.hud.toast_box.get_global_rect()
				t.check(not tr.intersects(r), "%s: the news %s and the card %s" % [who, tr, r])
				t.check(_view_of(vp).encloses(tr), "%s: the news %s is on the screen" % [who, tr])
			else:
				t.check(step != "card and news", "%s: the news is up" % who)
			var was: int = hit[0]
			Rig.click_at(m.get_viewport(), (box.find_child("Show", true, false) as Button).get_global_rect().get_center())
			t.check(hit[0] == was + 1 and not desk.is_open(), "%s: a click on Show arrives (%d) and the desk makes way" % [who, hit[0] - was])
			m.open_diplomacy()
			desk = m.civ_desk
			_army_calm(m, box, [desk.root])
		var strip: Control = desk.panel.find_child("NewsRoom", true, false)
		m.hud.stand_card(box, null, 0.0)
		t.check(strip == null or not strip.visible, "%s: the army left, the desk's strip is shut" % vp)
		_army_calm(m, box, [desk.root])
		desk.close()
		_army_calm(m, box)
		# Show looked at the place from above: the Command card stands there now, and the card goes round it.
		var cc: Rect2 = m.hud._command_card_rect()
		print("SAY small9 desk shut %s: card %s, own %s, Command card %s" % [vp, box.get_global_rect(), own, cc])
		t.check(m.command.active and cc.has_area(), "%s: Show opened the look from above (%s)" % [vp, cc])
		t.check(box.is_visible_in_tree() and _view_of(vp).encloses(box.get_global_rect()) and not box.get_global_rect().intersects(cc),
			"%s: the desk shut, the card %s stands clear of the Command card %s" % [vp, box.get_global_rect(), cc])
		m.command.leave(true)
		_army_calm(m, box)
		t.check(box.get_parent() == m.hud.root and box.get_global_rect() == own, "%s: the look from above left too, the card is back at %s: %s" % [vp, own, box.get_global_rect()])
		m.get_parent().queue_free()
	t.check(stood > 0, "the card stood on the desk at some size")
	GameTheme.ui_scale = keep

## Every other big window. small-9: the card was away while one was open, so he read on while the army stood at his town.
## Now it is up, on the page's strip for news or as a bar over the window, on none of its words and buttons, and its Show
## button shuts the window and looks at the place.
func scene_test_small6_army_card_and_the_big_windows(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SMALL + WIDE:
		var m = _game(t, vp)
		var box := _army_up(m)
		_army_calm(m, box)
		for pg: Array in _pages(m) + [["Build", m.inventory, func(): m.inventory.open(m.sim)],
				["Build, full stock", m.inventory, func(): m.sim.colony.stock.fill(9999); m.inventory.open(m.sim)],   # its widest and longest
				["Build, the stock grows", m.inventory, func(): _stock_grows(m, box)]]:
			var scr = pg[1]
			var who := "%s %s" % [vp, pg[0]]
			(pg[2] as Callable).call()
			_page_calm(m, scr)
			_army_calm(m, box, [scr.root])
			var r: Rect2 = box.get_global_rect()
			var pr: Rect2 = scr.panel.get_global_rect()
			var over: Array = UL._words(scr.panel).filter(func(w): return r.intersects(w[1]))
			var press: Array = scr.panel.find_children("*", "Control", true, false).filter(func(b):
				return _takes_click(b) and b.is_visible_in_tree() and _seen_of(b, scr.panel).intersects(r)).map(func(b): return b.name)
			print("SAY small9 windows %s: window %s, card %s %s, %s, words %s, buttons %s" % [who, pr, "up" if box.is_visible_in_tree() else "away", r,
				"on it" if r.intersects(pr) else "beside it", over.slice(0, 3), press.slice(0, 3)])
			t.check(scr.is_open(), "%s is open" % who)
			t.check(box.is_visible_in_tree() and _view_of(vp).encloses(r), "%s: the card %s is wholly on the screen" % [who, r])
			t.check(not r.intersects(pr) or m.hud._layer_of(box) > m.hud._layer_of(scr.panel), "%s: the window lies over the card" % who)
			t.check(over.is_empty(), "%s: the card %s covers %d words: %s" % [who, r, over.size(), over.slice(0, 4)])
			t.check(press.is_empty(), "%s: the card %s covers buttons: %s" % [who, r, press])
			if scr == m.inventory and r.intersects(pr):      # the Build page keeps a strip for it, as the other pages do
				var strip: Control = scr.panel.find_child("NewsRoom", true, false)
				t.check(strip != null and strip.is_visible_in_tree() and strip.get_global_rect().grow(1.0).encloses(r),
					"%s: the card %s stands on the page's own strip %s" % [who, r, strip.get_global_rect() if strip != null else "(none)"])
			Rig.click_at(m.get_viewport(), (box.find_child("Show", true, false) as Button).get_global_rect().get_center())
			t.check(not scr.is_open(), "%s: Show shuts the window" % who)
			scr.close()
			_army_calm(m, box)
			t.check(box.visible, "%s shut, the card is back" % who)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## A Build page wider than the phone (longer words or numbers make it so) still keeps the card on the screen: it stands in
## the part of the page's column that is in sight.
func scene_test_small9_a_page_wider_than_the_phone(t) -> void:
	var keep: int = GameTheme.ui_scale
	var vp: Vector2i = SMALL[0]
	var m = _game(t, vp)
	var box := _army_up(m)
	m.inventory.open(m.sim)
	_page_calm(m, m.inventory)
	var strip: Control = m.inventory.panel.find_child("NewsRoom", true, false)
	t.check(strip != null, "%s: the Build page keeps a strip for the card" % vp)
	if strip == null:
		m.get_parent().queue_free()
		GameTheme.ui_scale = keep
		return
	(strip.get_parent() as Control).custom_minimum_size.x = 420
	_page_calm(m, m.inventory)
	_army_calm(m, box, [m.inventory.root])
	var page: Rect2 = m.inventory.panel.get_global_rect()
	var at: Rect2 = m.hud._desk_place(m.inventory.panel)
	var r: Rect2 = box.get_global_rect()
	print("SAY small9 wide page %s: window %s, place %s, card %s" % [vp, page, at, r])
	t.check(page.size.x > vp.x, "%s: the window %s is wider than the screen" % [vp, page])
	t.check(at.position.x >= 0.0 and at.end.x <= vp.x, "%s: the card's place %s is on the screen" % [vp, at])
	t.check(box.is_visible_in_tree() and _view_of(vp).encloses(r), "%s: the card %s is wholly on the screen" % [vp, r])
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The stock gets full while the page is open and the card is up on it.
func _stock_grows(m, box) -> void:
	m.sim.colony.stock.fill(0)
	m.inventory.open(m.sim)
	_page_calm(m, m.inventory)
	_army_calm(m, box, [m.inventory.root])
	m.sim.colony.stock.fill(9999)
	m.inventory.refresh(m.sim)
	var strip: Node = m.inventory.panel.find_child("NewsRoom", true, false)
	if strip != null:                                # none = the caller's check on the page's own strip says so
		strip._process(0.3)

## A button, a field, or a tile made of parts that takes the click itself (the Build page's).
static func _takes_click(c: Control) -> bool:
	return c is BaseButton or c is LineEdit or c is TextEdit or (c is Container and not c is ScrollContainer \
		and c.mouse_filter == Control.MOUSE_FILTER_STOP and not c.gui_input.get_connections().is_empty())

## What shows of `c`: the lists round it cut off the rest.
static func _seen_of(c: Control, top: Control) -> Rect2:
	var r := c.get_global_rect()
	var p := c.get_parent()
	while p != null and p != top:
		if p is Control and (p is ScrollContainer or p.clip_contents):
			r = r.intersection(p.get_global_rect())
		p = p.get_parent()
	return r

## small-9: the look for a free place for the card runs inside a frame. The place it finds is the one a look at every row
## finds, and its time on the fullest pages is told ("SAY small9 time", in ms; the aim is 4 ms for all of it).
func test_small9_free_place_is_the_highest_and_cheapest(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for round in 60:
		var hold: Array = []
		var words: Array = []
		for i in rng.randi_range(0, 60):
			(hold if i % 3 == 0 else words).append(Rect2(rng.randi_range(-20, 300), rng.randi_range(-20, 560), rng.randi_range(1, 120), rng.randi_range(1, 60)))
		var sz := Vector2(rng.randi_range(40, 300), rng.randi_range(10, 60))
		var best := Vector2(2, INF)
		for y in range(2, 569 - int(sz.y)):
			var cost: int = GameHud._bar_costs(Rect2(Vector2(10, y), sz), hold, words, 1 << 30)
			if cost < best.y:
				best = Vector2(y, cost)
		var got: Vector2 = GameHud._bar_row(10.0, sz, 2.0, 568.0 - sz.y, hold, words)
		t.check(got == best, "round %d: the place (row, cost) %s, by looking at every row %s" % [round, got, best])

## Every button and field in sight above `low`, found by looking at every node there is.
static func _all_holds(n: Node, on: int, low: int, cut: Rect2, skip: Node, out: Array) -> void:
	for c in n.get_children():
		if c == skip or c is Window or ((c is CanvasItem or c is CanvasLayer) and not c.visible):
			continue
		var lay: int = c.layer if c is CanvasLayer else on
		var see := cut
		if c is Control and lay >= low:
			see = cut.intersection(c.get_global_rect())
			if _takes_click(c) and see.has_area():
				out.append([see, c.name])
			if not (c.clip_contents or c is ScrollContainer):
				see = cut
		_all_holds(c, lay, low, see, skip, out)

func scene_test_small9_free_place_time(t) -> void:
	var keep: int = GameTheme.ui_scale
	var worst := 0.0
	for vp: Vector2i in [Vector2i(1920, 1080), Vector2i(320, 568)]:
		var m = _game(t, vp)
		var box := _army_up(m)
		_army_calm(m, box)
		var pages: Array = _pages(m).filter(func(p): return p[0] in ["People", "Research"])
		for id: Array in EconScreenT.PAGES:
			pages.append(["Economy " + String(id[0]), m.econ_screen, func():
				m.econ_screen.use_fake(EconFake.make("big"))
				m.econ_screen.open(m.sim)
				m.econ_screen.show_page(id[0])])
		pages.append(["Build", m.inventory, func(): m.inventory.open(m.sim)])
		for pg: Array in pages:
			(pg[2] as Callable).call()
			_page_calm(m, pg[1])
			_army_calm(m, box, [pg[1].root])
			var low := 99
			for c in m.hud.open_windows():
				low = mini(low, m.hud._layer_of(c.panel))
			var view := Rect2(Vector2.ZERO, m.hud._view())
			var sz: Vector2 = box.get_combined_minimum_size()
			var walk: Array = []
			var look: Array = []
			var whole: Array = []
			var hold: Array = []
			var words: Array = []
			for i in 5:
				hold = []
				words = []
				var t0 := Time.get_ticks_usec()
				GameHud._under_bar(m, 0, low, view, box, hold, words)
				var t1 := Time.get_ticks_usec()
				for x: float in [4.0, view.size.x * 0.3, view.size.x - sz.x - 4.0]:
					GameHud._bar_row(x, sz, 4.0, view.size.y - sz.y, hold, words)
				var t2 := Time.get_ticks_usec()
				m.hud._bar_key = []
				m.hud._bar_spot(box, sz, [i], float(GameTheme.ui_scale))
				walk.append(t1 - t0)
				look.append(t2 - t1)
				whole.append(Time.get_ticks_usec() - t2)
			for a: Array in [walk, look, whole]:
				a.sort()
			worst = maxf(worst, whole[2] / 1000.0)
			print("SAY small9 time %s %s: %d buttons, %d texts, walk %.2f, search %.2f, both %.2f (slowest of 5: %.2f)" % [vp, pg[0], hold.size(),
				words.size(), walk[2] / 1000.0, look[2] / 1000.0, whole[2] / 1000.0, whole[4] / 1000.0])
			var all: Array = []
			_all_holds(m, 0, low, view, box, all)
			var lost := all.filter(func(a): return not hold.any(func(h: Rect2): return h.encloses(a[0])))
			t.check(not all.is_empty() and lost.is_empty(), "%s %s: %d buttons in sight, not seen by the card: %s" % [vp, pg[0], all.size(), lost.slice(0, 4)])
			m.hud._bar_key = []
			pg[1].close()
			_army_calm(m, box)
		m.get_parent().queue_free()
	print("SAY small9 time worst %.2f ms" % worst)
	GameTheme.ui_scale = keep
