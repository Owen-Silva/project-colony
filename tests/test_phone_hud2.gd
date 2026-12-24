extends RefCounted
## Lane phone-hud, second part: five smaller faults of small windows a second reader named, each measured on the real
## screens. Players list after a turn of the phone, a chart's hover, the names on price cards, pins at one end, the town log.

const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const EconChart = preload("res://ui/econ/econ_chart.gd")
const PT = preload("res://tests/test_phone_tables.gd")
const PE = preload("res://tests/test_polish_1210e.gd")
const N3 = preload("res://tests/test_nits_3.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const Rig = preload("res://tests/clicks_rig.gd")

static func _line_at_top(p) -> int:
	for i in p.list_box.get_child_count():
		var c := p.list_box.get_child(i) as Control
		if c.is_visible_in_tree() and c.get_global_rect().end.y > p.page_scroll.global_position.y + 1.0:
			return i
	return -1

func scene_test_phone_hud2_players_list_keeps_its_place_when_turned(t) -> void:
	var was := GameTheme.ui_scale
	for turn: Array in [[Vector2i(393, 852), Vector2i(568, 320)], [Vector2i(568, 320), Vector2i(393, 852)], [Vector2i(320, 568), Vector2i(568, 320)]]:
		var sv: SubViewport = PE._viewport(t, turn[0])
		var p = PlayersPanel.new()
		sv.add_child(p)
		PE._scale(p)
		p.open(PT.hosts(12))
		PT._lay(p)
		var what := "%s -> %s" % turn
		var scrolls: bool = p.page_scroll != null and p.list_box.get_child_count() >= 12
		t.check(scrolls, what + ": the list scrolls")
		if not scrolls:
			PE._done(sv, was)
			continue
		var line := mini(4, p.list_box.get_child_count() - 1)
		p.page_scroll.scroll_vertical = roundi((p.list_box.get_child(line) as Control).global_position.y - p._page.global_position.y)
		PT._lay(p)
		t.check(_line_at_top(p) == line, "%s: line %d is at the top before (%d)" % [what, line, _line_at_top(p)])
		sv.size = turn[1]
		PT._lay(p)
		if p.has_method("_to_place"):      # a frame later in the game: a headless test has no frames
			p._to_place()
		PT._lay(p)
		print("SAY phone-hud2 players %s: line %d, now %d (scrolled %s)" % [what, line, _line_at_top(p), p.page_scroll.scroll_vertical if p.page_scroll != null else -1])
		t.check(p.page_scroll != null and _line_at_top(p) == line, "%s: line %d is still at the top (%d)" % [what, line, _line_at_top(p)])
		PE._done(sv, was)

## The hover over each drawn point names that point.
func scene_test_phone_hud2_chart_hover_names_the_point_under_it(t) -> void:
	var was := GameTheme.ui_scale
	for n: int in [2, 7, 30, 90]:
		for labels in [true, false]:
			var ch = EconChart.new()
			ch.art_size = Vector2i(150, 60)
			t.root.add_child(ch)
			ch.size = Vector2(300, 120)
			var vals: Array = range(1000, 1000 + n)
			ch.set_data([vals], [EconChart.LINE_TEAL], {"labels": labels, "x_label": func(i): return "point %d" % i})
			var bad := []
			for i: int in [0, n / 2, n - 1]:
				var x: int = 2 + ch._left + i * (150 - 5 - ch._left) / (n - 1)      # where _redraw puts it
				var said: String = ch._get_tooltip(Vector2((x + 0.5) * ch.size.x / 150.0, 60))
				if absi(int(said.get_slice(":", 0).trim_prefix("point ")) - i) > (0 if i in [0, n - 1] else 1):
					bad.append("point %d at %d: '%s'" % [i, x, said])
			t.check(bad.is_empty(), "%d points, labels %s: %s" % [n, labels, bad])
			ch.queue_free()
	GameTheme.ui_scale = was

func scene_test_phone_hud2_price_cards_explain_their_names(t) -> void:
	var was := GameTheme.ui_scale
	var pt = PT.new()
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		var pair: Array = pt._econ(t, vp, "prices")
		var page = pair[1].pages["prices"]
		var want := {}
		for l in EconPhone.parts(page.head).get_children():
			if l is Label:
				want[l.text] = l.tooltip_text
		var seen := {}
		var bad := []
		for row: Control in PT._rows_of(page):
			for l: Label in row.find_children("*", "Label", true, false):
				if l.is_visible_in_tree() and l.text in ["Now", "Trend", "Sold/day", "Today"]:
					seen[l.text] = true
					if l.tooltip_text != want.get(l.text, "") or l.tooltip_text == "" or l.mouse_filter == Control.MOUSE_FILTER_IGNORE:
						bad.append("%s '%s': '%s'" % [row.name, l.text, l.tooltip_text])
		t.check(want.has("Now") and want.has("Sold/day"), "%s: the head's names: %s" % [vp, want.keys()])
		t.check(seen.has("Now") and seen.has("Sold/day"), "%s: cards with names: %s" % [vp, seen.keys()])
		t.check(bad.is_empty(), "%s: %d names without their explanation: %s" % [vp, bad.size(), bad.slice(0, 3)])
		pair[0].free()
	GameTheme.ui_scale = was

## Several places far off one way: their pins stand at one end, and no distance is printed over another.
func scene_test_phone_hud2_pins_at_one_end_print_apart(t) -> void:
	var was := GameTheme.ui_scale
	var pt = PT.new()
	var m = pt._with_panel(t, Vector2i(568, 320))
	var mk = m.wp_markers
	t.check(not mk.panel_rects().is_empty(), "a panel is docked: %s" % [mk.panel_rects()])
	var words := 0
	for way: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1)]:
		for n: int in [2, 4, 6]:
			var list := []
			for i in n:
				var far := 220 + 31 * i
				list.append([m.sim.hero_tile() + (Vector2i(way.x * far, i * 3) if way.x != 0 else Vector2i(i * 3, -120 - 11 * i)), "Old harbour %d" % i])
			PT._places(m, list)
			mk._process(0.016)
			mk.dry = true
			mk._draw_markers()
			var texts: Array = mk.mark_rects().filter(func(r: Rect2): return r.size.y < r.size.x)
			words += texts.size()
			var bad := []
			for i in texts.size():
				for j in i:
					if (texts[i] as Rect2).intersects(texts[j]):
						bad.append("%s on %s" % [Rect2i(texts[i]), Rect2i(texts[j])])
			print("SAY phone-hud2 pins %s x%d: %d texts, over each other %d" % [way, n, texts.size(), bad.size()])
			t.check(bad.is_empty(), "%d places %s: %d texts, over each other: %s" % [n, way, texts.size(), bad.slice(0, 3)])
	t.check(words >= 9, "distances were printed (%d)" % words)
	m.get_parent().queue_free()
	GameTheme.ui_scale = was

func scene_test_phone_hud2_town_log_is_whole_on_a_thin_page(t) -> void:
	var was := GameTheme.ui_scale
	var n3 = N3.new()
	for vp: Vector2i in [Vector2i(320, 568), Vector2i(393, 852)]:
		var m = n3._main_at(t, vp)
		var p = m.cit_ui.people
		p.open()
		var l: Label = p.log_label
		for round in 2:
			for i in 6:
				Rig.settle(m)
				p._fit()
				n3._lay(p.root)
			if round == 0:
				l.text = "%s\n%s" % [PT.MARKET, PT.MARKET]
		var r: Rect2 = p.panel.get_global_rect()
		print("SAY phone-hud2 log %s: %d of %d lines, clip %s, page %s, bar %s" % [vp, l.get_visible_line_count(), l.get_line_count(), l.clip_text, r, m.menu_bar.bar_rect()])
		t.check(l.autowrap_mode != TextServer.AUTOWRAP_OFF and not l.clip_text and l.get_line_count() >= 3, "%s: a long line goes on to another (%d)" % [vp, l.get_line_count()])
		t.check(l.get_visible_line_count() == l.get_line_count(), "%s: every line shows" % vp)
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(r) and r.encloses(l.get_global_rect()), "%s: the page %s is on the screen with its foot %s" % [vp, r, l.get_global_rect()])
		t.check(not r.intersects(m.menu_bar.bar_rect()), "%s: the page is off the menu bar" % vp)
		t.check(l.get_global_rect().position.y >= p._body.get_global_rect().end.y - 0.5, "%s: the foot is under the lists" % vp)
		t.check(p.d.work.max_lines_visible == (-1 if vp.y >= 600 else p.WORK_LINES), "%s: Work's own rule stays" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = was
