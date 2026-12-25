extends RefCounted
## Lane small-4: news that comes in while a full page is open takes room from the page (ui/news_room.gd).
## Research: its sideways bar and every card can still be got at. Every phone page: the button the player holds, or
## pressed a moment ago, stays in view, and the click still counts. Pressed with a real mouse button.
## Red proof: ui/news_room.gd and ui/tech_screen.gd as they were before the lane turn both tests red.

const GameTheme = preload("res://ui/game_theme.gd")
const UL = preload("res://tests/test_ui_left.gd")
const PH = preload("res://tests/test_phone_hud.gd")

const VIEWS := [Vector2i(568, 320), Vector2i(393, 852), Vector2i(1280, 720)]
const PHONES := [Vector2i(568, 320), Vector2i(393, 852)]

var ph := PH.new()

## What can be seen of `c`: cut by every box round it that clips.
static func _seen(c: Control) -> Rect2:
	var r := c.get_global_rect()
	var p := c.get_parent()
	while p is Control:
		if (p as Control).clip_contents or p is ScrollContainer:
			r = r.intersection((p as Control).get_global_rect())
		p = p.get_parent()
	return r

static func _whole(c: Control) -> bool:
	var v := _seen(c)
	return v.size.y >= c.size.y - 0.5 and v.size.x >= c.size.x - 0.5

func _calm(m, scr) -> void:
	var strip: Control = scr.panel.find_child("NewsRoom", true, false)
	for i in 3:
		ph._page_calm(m, scr)
		if strip != null and strip.has_method(&"look"):
			strip.look()                       # with real frames the lists call it when they are laid out

## No news on the screen and none waiting (clear_news leaves the one that is up), and the mouse on nothing: the
## Research page says more about a card under the mouse, which takes a line.
func _quiet(m, scr) -> void:
	m.hud.clear_news()
	for news: String in [UL.SHORT, UL.LONG]:
		m.hud.drop_toast(news)
	_mouse(m, Vector2.ZERO)
	_calm(m, scr)

func _mouse(m, at: Vector2, btn := MOUSE_BUTTON_NONE, down := false) -> void:
	var e: InputEventMouse
	if btn == MOUSE_BUTTON_NONE:
		e = InputEventMouseMotion.new()
	else:
		e = InputEventMouseButton.new()
		e.button_index = btn
		e.pressed = down
	e.position = at
	e.global_position = at
	m.get_viewport().push_input(e, true)

func scene_test_news_view_research_is_all_there_with_news_open(t) -> void:
	var keep: int = GameTheme.ui_scale
	var stood := 0
	for vp: Vector2i in VIEWS:
		var m = ph._game(t, vp)
		ph._calm(m)
		var scr = m.tech_screen
		var ts: ScrollContainer = scr.tree_scroll
		scr.open(m.sim)
		_quiet(m, scr)
		var panel_was: Rect2 = scr.panel.get_global_rect()
		var h_was := ts.size.y
		for news: String in [UL.SHORT, UL.LONG]:
			var who := "%s %s" % [vp, "long" if news == UL.LONG else "short"]
			_quiet(m, scr)
			m.hud.toast(news, [], 600000)
			_calm(m, scr)
			t.check(m.hud.toast_box.is_visible_in_tree(), "%s: the news is up" % who)
			stood += int(m.hud.toast_over)            # else it found room beside the page
			t.check(scr.panel.get_global_rect() == panel_was, "%s: the page keeps its place: %s, was %s" % [who, scr.panel.get_global_rect(), panel_was])
			var bar := ts.get_h_scroll_bar()
			# Without real frames a list never lays out its bars: the bar stands on the foot of the list, so that is looked at.
			var high := bar.get_combined_minimum_size().y
			var foot := Rect2(ts.global_position + Vector2(0.0, ts.size.y - high), Vector2(ts.size.x, high))
			t.check(high > 0.0 and bar.visible and _seen(ts).encloses(foot), "%s: the sideways bar is in view: %s, the list is seen %s" % [who, foot, _seen(ts)])
			t.check(not m.hud.toast_box.get_global_rect().intersects(foot), "%s: the news is not on it" % who)
			var missed := []
			var cut := []
			for id: String in scr.cards:
				var card: Button = scr.cards[id]
				if not card.is_visible_in_tree():
					continue
				ts.scroll_horizontal = int(card.position.x)
				ts.scroll_vertical = int(card.position.y)
				UL._sort(ts)
				if not _whole(card):
					cut.append(id)
				_mouse(m, card.get_global_rect().get_center())
				var on: Control = m.get_viewport().gui_get_hovered_control()
				if on == null or not (on == card or card.is_ancestor_of(on)):
					missed.append(id)
			print("SAY news-view %s: on the page %s, list %d high (%d without news), bar at %s, missed %s, cut %s" % [who, m.hud.toast_over, ts.size.y, h_was, foot, missed.size(), cut.size()])
			t.check(missed.is_empty(), "%s: %d cards can not be clicked: %s" % [who, missed.size(), missed.slice(0, 5)])
			t.check(cut.is_empty(), "%s: %d cards never show whole: %s" % [who, cut.size(), cut.slice(0, 5)])
			ts.scroll_horizontal = 0
			ts.scroll_vertical = 0
		_quiet(m, scr)
		t.check(ts.size.y == h_was, "%s: the list has its height back: %s, was %s" % [vp, ts.size.y, h_was])
		scr.close()
		m.get_parent().queue_free()
	t.check(stood >= 2, "news stood on the page %d times" % stood)
	GameTheme.ui_scale = keep

## The lowest whole button in a part of the page that gives up height.
static func _lowest(scr) -> BaseButton:
	var best: BaseButton = null
	for b: BaseButton in scr.panel.find_children("*", "BaseButton", true, false):
		if not b.is_visible_in_tree() or b.disabled or not _whole(b) or b.get_global_rect().size.y < 4.0:
			continue
		var p := b.get_parent()
		while p != scr.panel and not p is ScrollContainer and not String(p.name).ends_with("Hold"):
			p = p.get_parent()
		if p != scr.panel and (best == null or b.get_global_rect().end.y > best.get_global_rect().end.y):
			best = b
	return best

func scene_test_news_view_a_held_button_stays_in_view(t) -> void:
	var keep: int = GameTheme.ui_scale
	var tried := 0
	for vp: Vector2i in PHONES:
		var m = ph._game(t, vp)
		ph.ul._squads(t, m)
		ph._calm(m)
		for pg: Array in ph._pages(m):
			var scr = pg[1]
			for let_go: bool in [false, true]:
				(pg[2] as Callable).call()
				_quiet(m, scr)
				var b := _lowest(scr)
				var who := "%s %s %s" % [vp, pg[0], "pressed" if let_go else "held"]
				if b == null:
					print("SAY news-view %s: no button in the part that gives way" % who)
					scr.close()
					continue
				var strip: Control = scr.panel.find_child("NewsRoom", true, false)
				var hits := [0]
				b.pressed.connect(func(): hits[0] += 1)
				var at := b.get_global_rect().get_center()
				var was := b.get_global_rect()
				_mouse(m, at)
				_mouse(m, at, MOUSE_BUTTON_LEFT, true)
				if let_go:
					for c in b.pressed.get_connections():          # the press itself does nothing here: the page stays as it is
						b.pressed.disconnect(c.callable)
					_mouse(m, at, MOUSE_BUTTON_LEFT, false)
				for news: String in [UL.SHORT, UL.LONG]:
					if let_go and strip != null and "_ms" in strip:
						strip._ms = Time.get_ticks_msec()          # a moment ago, however slow the machine
					m.hud.clear_news()
					m.hud.toast(news, [], 600000)
					_calm(m, scr)
					if not is_instance_valid(b):
						t.check(false, "%s: the page drew the button anew" % who)
						break
					tried += int(m.hud.toast_over)
					print("SAY news-view %s %s: '%s' stood %s, now %s, seen %s, news on the page %s" % [who, "long" if news == UL.LONG else "short", b.name, was, b.get_global_rect(), _seen(b), m.hud.toast_over])
					t.check(_whole(b), "%s: %s seen %s of %s" % [who, b.name, _seen(b), b.get_global_rect()])
				if not let_go and is_instance_valid(b):
					_mouse(m, at, MOUSE_BUTTON_LEFT, false)
					t.check(hits[0] == 1, "%s: the click counts once, counted %d" % [who, hits[0]])
				m.hud.clear_news()
				if scr.is_open():
					scr.close()
		m.get_parent().queue_free()
	t.check(tried >= 10, "news stood on the page %d times" % tried)
	GameTheme.ui_scale = keep
