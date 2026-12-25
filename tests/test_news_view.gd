extends RefCounted
## Lane small-4: news that comes in while a full page is open takes room from the page (ui/news_room.gd).
## Research: its sideways bar and every card can still be got at. Every phone page: the button the player holds, or
## pressed a moment ago, stays in view, and the click still counts. Pressed with a real mouse button.
## Red proof: ui/news_room.gd and ui/tech_screen.gd as they were before the lane turn both tests red.
## small-5: the end of every page can be got at with the page's scroll bar alone and with a finger alone too.

const GameTheme = preload("res://ui/game_theme.gd")
const UL = preload("res://tests/test_ui_left.gd")
const PH = preload("res://tests/test_phone_hud.gd")
const NewsRoom = preload("res://ui/news_room.gd")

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
	for i in 3:                            # the game's own news may come up as the page opens: it goes too
		if not m.hud.toast_box.visible:
			break
		print("SAY news-view the game's own news on %s: %s" % [scr.name, m.hud._toast])
		m.hud.clear_news()
		m.hud.drop_toast(m.hud._toast)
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

## small-5: a page is closed while news stands on it, the news runs out, the page is opened again: it is whole, with
## nothing scrolled away and no bar, as if there had been no news.
func scene_test_news_view_closed_with_news_opens_whole(t) -> void:
	var keep: int = GameTheme.ui_scale
	var tried := 0
	for vp: Vector2i in [Vector2i(568, 320), Vector2i(393, 852), Vector2i(1280, 720)]:
		var m = ph._game(t, vp)
		ph.ul._squads(t, m)
		ph._calm(m)
		for pg: Array in ph._pages(m):
			var scr = pg[1]
			var strip: Control = scr.panel.find_child("NewsRoom", true, false)
			if strip == null or not strip.has_method(&"take"):
				continue
			var who := "%s %s" % [vp, pg[0]]
			(pg[2] as Callable).call()
			_quiet(m, scr)
			var before := _sizes(scr, strip)
			for quiet_first: bool in [false, true]:
				m.hud.toast(UL.LONG, [], 600000)
				_calm(m, scr)
				if not strip.visible:
					continue
				tried += 1
				for box in strip._holds:
					box.to(10000.0)
				UL._sort(scr.root)
				if quiet_first:               # the news goes in the same breath as the page, before the hud looks again
					m.hud.clear_news()
					m.hud.drop_toast(UL.LONG)
				if scr.is_open():
					scr.close()
				ph._calm(m)
				m.hud.clear_news()
				m.hud.drop_toast(UL.LONG)
				ph._calm(m)
				t.check(not m.hud.toast_box.visible, "%s: setup: the news has run out" % who)
				(pg[2] as Callable).call()
				_quiet(m, scr)
				t.check(not strip.visible, "%s: no strip without news" % who)
				for box in strip._holds:
					t.check(box.less == 0.0 and box.down == 0.0 and not box.bar.visible, "%s %s: gives up %d, scrolled %d, bar %s" % [who, box.name, box.less, box.down, box.bar.visible])
				var after := _sizes(scr, strip)
				t.check(after == before, "%s: as before the news: %s, was %s" % [who, after, before])
			if scr.is_open():
				scr.close()
		m.get_parent().queue_free()
	print("SAY news-view closed with news on it: %d times" % tried)
	t.check(tried >= 10, "a page was closed under its news %d times" % tried)
	GameTheme.ui_scale = keep

static func _sizes(scr, strip) -> Array:
	var out := [scr.panel.size]
	for box in strip._holds:
		out.append([box.size, box.part.position, box.part.size])
	return out

const FOOT_VIEWS := [Vector2i(568, 320), Vector2i(393, 852), Vector2i(320, 568), Vector2i(1280, 720)]

## A spot in `box` where nothing takes the finger itself, as low or as high as there is one.
func _bare(m, box: Control, low: bool) -> Vector2:
	var r := _seen(box)
	for i in 24:
		var y := r.size.y * (i + 0.5) / 24.0
		for x: float in [0.5, 0.25, 0.75, 0.05, 0.95, 0.4, 0.6]:
			var at := r.position + Vector2(r.size.x * x, r.size.y - y if low else y)
			_mouse(m, at)
			var c: Node = m.get_viewport().gui_get_hovered_control()
			while c != null and c != box and not (c is BaseButton or c is Range or c is LineEdit):
				c = c.get_parent()
			if c == box:
				return at
	return Vector2.INF

func _finger(m, a: Vector2, b: Vector2, btn := MOUSE_BUTTON_NONE, down := false) -> void:
	var e: InputEventMouse = InputEventMouseMotion.new() if btn == MOUSE_BUTTON_NONE else InputEventMouseButton.new()
	if btn != MOUSE_BUTTON_NONE:
		(e as InputEventMouseButton).button_index = btn
		(e as InputEventMouseButton).pressed = down
	else:
		(e as InputEventMouseMotion).relative = b - a
	e.device = InputEvent.DEVICE_ID_EMULATION           # what the engine makes of a touch
	e.position = b
	e.global_position = b
	m.get_viewport().push_input(e, true)

## Drag until the part stops moving; true = it showed its end (or its top) then.
func _finger_to(m, scr, box: Control, part: Control, end: bool) -> bool:
	for turn in 60:
		var was := part.global_position.y
		var a := _bare(m, box, end)
		if a == Vector2.INF:
			return false
		var b := a + Vector2(0.0, -box.size.y * 0.6 if end else box.size.y * 0.6)
		_finger(m, a, a, MOUSE_BUTTON_LEFT, true)
		for i in 4:
			_finger(m, a.lerp(b, i / 4.0), a.lerp(b, (i + 1) / 4.0))
			UL._sort(scr.root)
		_finger(m, b, b, MOUSE_BUTTON_LEFT, false)
		if part.global_position.y == was:
			break
	return _at_end(box, part) if end else absf(part.global_position.y - box.global_position.y) < 0.6

## small-5: a list inside the part cuts off its lower rows. The bare spot under the list, where a cut-off button would
## be, still drags the page; the button that shows takes the finger itself.
func scene_test_news_view_a_cut_off_button_leaves_the_finger(t) -> void:
	var m = ph._game(t, Vector2i(393, 852))
	var panel := PanelContainer.new()
	var col := VBoxContainer.new()
	var part := Control.new()
	part.name = "Part"
	part.custom_minimum_size = Vector2(300, 400)
	var list := ScrollContainer.new()
	list.position = Vector2.ZERO
	list.size = Vector2(300, 100)
	var rows := Control.new()
	rows.custom_minimum_size = Vector2(280, 300)
	var btns: Array = []
	for y: float in [20.0, 150.0]:
		var b := Button.new()
		b.position = Vector2(20, y)
		b.size = Vector2(200, 40)
		rows.add_child(b)
		btns.append(b)
	list.add_child(rows)
	part.add_child(list)
	col.add_child(part)
	panel.add_child(col)
	m.hud.root.add_child(panel)
	var strip = NewsRoom.add(panel, part, [part])
	strip.custom_minimum_size.y = 60.0
	strip.visible = true
	panel.size = panel.get_combined_minimum_size()
	UL._sort(panel)
	var box: Control = strip._holds[0]
	var shown: Vector2 = btns[0].get_global_rect().get_center()
	var cut: Vector2 = btns[1].get_global_rect().get_center()
	t.check(box.less > 0.0 and box.get_global_rect().has_point(shown) and box.get_global_rect().has_point(cut), "setup: both spots are in the box %s: %s, %s" % [box.get_global_rect(), shown, cut])
	t.check(list.get_global_rect().has_point(shown) and not list.get_global_rect().has_point(cut), "setup: the list %s cuts off the second button" % list.get_global_rect())
	strip._take_box(cut)
	t.check(strip._box == box, "the bare spot under the list drags the page")
	t.check(strip._under.is_empty(), "and that list is not under the finger")
	strip._take_box(shown)
	t.check(strip._box == null, "the button that shows takes the finger")
	strip._press(cut)
	t.check(strip._btn == null, "a press on the bare spot is no press of the cut-off button")
	strip._press(shown)
	t.check(strip._btn == btns[0], "a press on the button that shows is one")
	m.get_parent().queue_free()

static func _at_end(box: Control, part: Control) -> bool:
	return absf(_foot(part) - box.get_global_rect().end.y) < 0.6

## Where the last thing a player can see in `part` ends, on the screen: a word, a button, a frame, a picture. What a list
## cuts off ends at the list's edge. (A part can be taller than what stands in it: that room is empty.)
static func _foot(part: Control) -> float:
	var low := part.global_position.y
	for c: Control in [part] + part.find_children("*", "Control", true, false):
		if not c.is_visible_in_tree():
			continue
		var sideways: bool = c is ScrollContainer and c.get_h_scroll_bar().visible
		var ink: bool = c.text != "" if c is Label else not (c is Container or c.get_class() == "Control") or c is PanelContainer
		if not (ink or sideways or c.has_method(&"_draw") or not c.get_signal_connection_list(&"draw").is_empty()):
			continue
		var y := c.get_global_rect().end.y
		var p: Control = c
		while p != part:
			p = p.get_parent()
			if p.clip_contents or p is ScrollContainer:
				y = minf(y, p.get_global_rect().end.y)
		low = maxf(low, y)
	return minf(low, part.get_global_rect().end.y)

const THREE := [Vector2i(1280, 720), Vector2i(393, 852), Vector2i(320, 568)]

## small-5: only what the news hides can be scrolled to. A page whose rows all end above the news stands still, with no
## bar (Army with no Barracks has three short rows in a tall box); a longer one stops with its last row at the box's edge.
func scene_test_news_view_scrolls_only_what_is_hidden(t) -> void:
	var keep: int = GameTheme.ui_scale
	var still := 0
	var moves := 0
	for vp: Vector2i in THREE:
		var m = ph._game(t, vp)
		ph._calm(m)
		for pg: Array in ph._pages(m):
			var scr = pg[1]
			(pg[2] as Callable).call()
			_quiet(m, scr)
			m.hud.toast(UL.LONG, [], 600000)
			_calm(m, scr)
			var strip: Control = scr.panel.find_child("NewsRoom", true, false)
			for box: Control in scr.panel.find_children("*Hold", "Container", true, false):
				var part: Control = box.get("part")
				if part == null or not box.is_visible_in_tree() or box.less <= 0.0:
					continue
				var who := "%s %s" % [vp, pg[0]]
				_hidden(t, strip, box, part, scr, who)
				if box.bar.visible:
					moves += 1
				else:
					still += 1
				if pg[0] != "Army" or box.bar.visible:
					continue
				# rows that come and go while the news is up: only the list is laid out anew, the strip looks by itself
				var more := ColorRect.new()
				more.custom_minimum_size = Vector2(20, 3000)
				scr.body.add_child(more)
				UL._sort(scr.scroll)
				strip._process(1.0)
				_hidden(t, strip, box, part, scr, who + ", longer")
				t.check(box.bar.visible, "%s: a longer list has a bar" % who)
				scr.body.remove_child(more)
				more.free()
				UL._sort(scr.scroll)
				strip._process(1.0)
				UL._sort(box)
				_hidden(t, strip, box, part, scr, who + ", short again")
			_quiet(m, scr)
			if scr.is_open():
				scr.close()
		m.get_parent().queue_free()
	print("SAY news-view only what is hidden: %d parts stood still, %d scrolled" % [still, moves])
	t.check(still >= 1 and moves >= 1, "both kinds were seen: %d stood still, %d scrolled" % [still, moves])
	GameTheme.ui_scale = keep

func _hidden(t, strip, box: Control, part: Control, scr, who: String) -> void:
	var top := box.global_position.y
	var hidden := maxf(0.0, _foot(part) - part.global_position.y - box.size.y)
	box.to(100000.0)
	UL._sort(scr.root)
	strip._place()
	var went := top - part.global_position.y
	print("SAY news-view hidden %s: box %d of %d, hidden %d, scrolls %d, bar %s" % [who, box.size.y, part.size.y, hidden, went, box.bar.visible])
	t.check(absf(went - hidden) < 0.6, "%s: the news hides %d, the page scrolls %d" % [who, hidden, went])
	t.check(box.bar.visible == (hidden > 0.5), "%s: a bar only for what is hidden (%d): %s" % [who, hidden, box.bar.visible])
	t.check(hidden <= 0.5 or _at_end(box, part), "%s: the last row stands at the box's edge" % who)
	box.to(0.0)
	UL._sort(scr.root)
	strip._place()

func scene_test_news_view_a_bar_and_a_finger_reach_the_end(t) -> void:
	var keep: int = GameTheme.ui_scale
	var tried := {}
	for vp: Vector2i in FOOT_VIEWS:
		var m = ph._game(t, vp)
		ph.ul._squads(t, m)
		ph._calm(m)
		for pg: Array in ph._pages(m):
			var scr = pg[1]
			(pg[2] as Callable).call()
			_quiet(m, scr)
			m.hud.toast(UL.LONG, [], 600000)
			_calm(m, scr)
			var strip: Control = scr.panel.find_child("NewsRoom", true, false)
			for box: Control in scr.panel.find_children("*Hold", "Container", true, false):
				var part: Control = box.get("part")
				if part == null or not box.is_visible_in_tree() or _foot(part) - part.global_position.y - box.size.y < 1.0:
					continue
				var who := "%s %s" % [vp, pg[0]]
				tried[pg[0]] = int(tried.get(pg[0], 0)) + 1
				t.check(not _at_end(box, part), "%s: setup: its end is not in view" % who)
				# the bar: in the page, on no part of the box, off the news, and dragged with the mouse
				var bars := strip.find_children("*", "VScrollBar", true, false).filter(func(b): return b.is_visible_in_tree())
				t.check(bars.size() == 1, "%s: %d bars for the part that gives way" % [who, bars.size()])
				if bars.size() == 1:
					var bar: VScrollBar = bars[0]
					var r := bar.get_global_rect()
					t.check(scr.panel.get_global_rect().encloses(r), "%s: the bar %s is in the page %s" % [who, r, scr.panel.get_global_rect()])
					t.check(not r.grow(-0.5).intersects(box.get_global_rect()), "%s: the bar %s is off the words %s" % [who, r, box.get_global_rect()])
					t.check(not r.intersects(m.hud.toast_box.get_global_rect()), "%s: the bar is off the news" % who)
					for end: bool in [true, false]:
						var x := r.get_center().x
						var y := r.position.y + r.size.y * (bar.value + bar.page * 0.5) / bar.max_value
						var to := r.end.y + r.size.y if end else r.position.y - r.size.y
						_mouse(m, Vector2(x, y))
						t.check(m.get_viewport().gui_get_hovered_control() == bar, "%s: the mouse is on the bar, not on %s" % [who, m.get_viewport().gui_get_hovered_control()])
						_mouse(m, Vector2(x, y), MOUSE_BUTTON_LEFT, true)
						_mouse(m, Vector2(x, to))
						_mouse(m, Vector2(x, to), MOUSE_BUTTON_LEFT, false)
						UL._sort(scr.root)
						var good := _at_end(box, part) if end else absf(part.global_position.y - box.global_position.y) < 0.6
						t.check(good, "%s: the bar brings the %s: part %s in %s" % [who, "end" if end else "top", part.get_global_rect(), box.get_global_rect()])
				# a finger
				var spot := _bare(m, box, true)
				print("SAY news-view %s: %s shows %d of %d, bars %d, bare spot %s" % [who, box.name, box.size.y, part.size.y, bars.size(), spot])
				t.check(spot != Vector2.INF, "%s: there is a bare spot for a finger" % who)
				t.check(_finger_to(m, scr, box, part, true), "%s: a finger brings the end: part %s in %s" % [who, part.get_global_rect(), box.get_global_rect()])
				t.check(_finger_to(m, scr, box, part, false), "%s: a finger brings the top back: part %s in %s" % [who, part.get_global_rect(), box.get_global_rect()])
			_quiet(m, scr)
			t.check(strip.find_children("*", "VScrollBar", true, false).all(func(b): return not b.is_visible_in_tree()), "%s %s: no bar is left behind" % [vp, pg[0]])
			if scr.is_open():
				scr.close()
		m.get_parent().queue_free()
	t.check(tried.size() >= 5, "pages with a part that gave way: %s" % str(tried))
	GameTheme.ui_scale = keep
