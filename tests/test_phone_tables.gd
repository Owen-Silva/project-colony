extends RefCounted
## Lane phone-tables: windows with tables in too little room, measured on the real built screens and pressed with real
## clicks. First the host's Players panel: many players, linked PCs and codes in a window lower than the list.

const GameTheme = preload("res://ui/game_theme.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const PE = preload("res://tests/test_polish_1210e.gd")
const SP = preload("res://tests/test_server_panel.gd")
const Look = preload("res://tests/phone_look.gd")
const EU = preload("res://tests/test_econ_ui.gd")
const GP = preload("res://tests/test_gov_phone.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const N3 = preload("res://tests/test_nits_3.gd")
const CV = preload("res://tests/test_courier_view.gd")
const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const WINDOWS := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(640, 360), Vector2i(393, 852), Vector2i(360, 740)]

func _none(t, bad: Array, what: String) -> void:
	t.check(bad.is_empty(), "%s: %s" % [what, bad.slice(0, 5)])

# --- The host's Players panel -------------------------------------------------------------------------------------

## A server's host with `n` players, all online. Every second one has two linked PCs, and one waits for a third.
static func hosts(n: int):
	var f = SP.AdminSession.new()
	f.role = "host"
	f.my_pid = 0
	f.list = []
	for i in n:
		f.list.append(PE._p(i, ["Maximiliana Oak", "Bartholomew Finch", "Wilhelmina Stone", "Al"][i % 4], 0 if i == 0 else 40 + i, i == 0, i == 0))
		if i % 2 == 0:
			f.pcs[i] = [{"id": "1a2b3c%02d" % i, "added": 0, "linked": 1765000000, "online": true}, {"id": "5e6f7a%02d" % i, "added": 0, "linked": 1765000000, "online": false}]
	f.links[0] = {"code": "LINK-0002", "expires": int(Time.get_unix_time_from_system()) + 80000}
	return f

static func _lay(p) -> void:
	for i in 3:
		PE._scale(p)
		PE._layout(p.root)
		if p.has_method("_fit_tall"):      # deferred in the game: a headless test has no frames
			p._fit_tall()
	PE._layout(p.root)
	WholeRows.flush()

func scene_test_pt_players_panel_stays_on_the_screen(t) -> void:
	var was := GameTheme.ui_scale
	var barred := 0
	for vp: Vector2i in WINDOWS:
		for n: int in [1, 6, 12]:
			var sv: SubViewport = PE._viewport(t, vp)
			var p = PlayersPanel.new()
			sv.add_child(p)
			PE._scale(p)
			var f = hosts(n)
			p.open(f)
			_lay(p)
			var what := "%s, %d players" % [vp, n]
			var screen := Rect2(Vector2.ZERO, Vector2(vp))
			t.check(p.rows.size() == n, "%s: a row each (%d)" % [what, p.rows.size()])
			t.check(screen.grow(0.5).encloses(p.panel.get_global_rect()), "%s: the panel is inside the window: %s" % [what, p.panel.get_global_rect()])
			var x := p.root.find_child("Close", true, false) as Button
			for c: Control in x.get_parent().get_children():
				if c is Label or c is Button:
					t.check(screen.encloses(c.get_global_rect()), "%s: '%s' of the title row is on the screen: %s" % [what, c.get("text"), c.get_global_rect()])
			_none(t, Look.past(p.root, vp.x), what + ": nothing past the sides")
			_none(t, Look.over(p.panel), what + ": nothing over anything else")
			# lane edge-032: the scroll bar stood against the rows' buttons
			var touch: Array = []
			var bar: Control = p.page_scroll.get_v_scroll_bar() if p.page_scroll != null else null
			if bar != null and bar.is_visible_in_tree():
				barred += 1
				# the list puts its bar in place a frame later: measured from the list's right edge, less the bar's width
				var edge: float = p.page_scroll.get_global_rect().end.x - bar.get_combined_minimum_size().x
				for b: Button in p._page.find_children("*", "Button", true, false):
					if b.is_visible_in_tree() and b.get_global_rect().end.x > edge - GameTheme.px(1) + 0.5:
						touch.append("%s %s" % [b.text, b.get_global_rect()])
				_none(t, touch, "%s: the buttons keep off the scroll bar, which begins at %.0f" % [what, edge])
			var lost: Array = []
			for key in p.buttons:
				var b: Button = p.buttons[key]
				if not b.is_visible_in_tree():
					continue
				_show(p, b)
				if not _seen(p, b, screen):
					lost.append("%s %s" % [key, b.get_global_rect()])
			_none(t, lost, what + ": every button can be brought on the screen")
			if n > 1:
				_press(t, sv, p, "kick_%d" % (n - 1), what)
				t.check(f.calls == [["kick", n - 1]], "%s: Kick on the last row: %s" % [what, f.calls])
			_press(t, sv, p, "stop", what)
			t.check((p.buttons["stop"] as Button).text == "Stop for everyone?", what + ": Stop server asks first")
			t.check(screen.grow(0.5).encloses(p.panel.get_global_rect()) and screen.encloses(x.get_global_rect()), "%s: asked, still inside: %s" % [what, p.panel.get_global_rect()])
			Rig.click_at(sv, x.get_global_rect().get_center())
			t.check(not p.is_open(), what + ": a click on Close closes it")
			PE._done(sv, was)
	t.check(barred > 0, "some of them scroll (%d)" % barred)

## The same window made lower, then high again: the scroll comes and goes, and the panel is what a fresh one is.
func scene_test_pt_players_panel_scrolls_only_when_too_tall(t) -> void:
	var was := GameTheme.ui_scale
	var got: Array = []
	for first: Vector2i in [Vector2i(1920, 1080), Vector2i(1024, 768)]:
		var sv: SubViewport = PE._viewport(t, first)
		var p = PlayersPanel.new()
		sv.add_child(p)
		PE._scale(p)
		p.open(hosts(12))
		_lay(p)
		t.check(p.page_scroll != null and not p.phone, "%s: 12 players scroll" % first)
		p.session.list = p.session.list.slice(0, 2)
		p.session.roster_changed.emit()
		sv.size = Vector2i(1920, 1080)
		_lay(p)
		t.check(p.page_scroll == null and p.list_box.get_parent() == p.panel.get_child(0), "%s then two players in a big window: no scroll left" % first)
		got.append(Look.leaves(p.panel).map(func(c): return [String(c.get("text")), c.get_global_rect()]))
		PE._done(sv, was)
	t.check(got[0] == got[1], "every word and button at the same place (%d and %d)" % [got[0].size(), got[1].size()])

static func _show(p, b: Control) -> void:
	if p.page_scroll != null and p.page_scroll.is_ancestor_of(b):
		p.page_scroll.ensure_control_visible(b)
		_lay(p)

static func _seen(p, b: Control, screen: Rect2) -> bool:
	var r := b.get_global_rect()
	return screen.encloses(r) and (p.page_scroll == null or not p.page_scroll.is_ancestor_of(b) or p.page_scroll.get_global_rect().grow(0.5).encloses(r))

func _press(t, sv: SubViewport, p, key: String, what: String) -> void:
	var b: Button = p.buttons[key]
	_show(p, b)
	t.check(_seen(p, b, Rect2(Vector2.ZERO, Vector2(sv.size))), "%s: %s is whole on the screen: %s" % [what, key, b.get_global_rect()])
	Rig.click_at(sv, b.get_global_rect().get_center())
	_lay(p)

# --- The economy window's tables ----------------------------------------------------------------------------------

const UPRIGHT := [Vector2i(393, 852), Vector2i(360, 740)]
## The figures' names each table must say in every row that has the figure (the header they stood in is gone).
const NAMES := {
	"prices": ["Now", "Trend", "Sold/day", "Today"],
	"exchange": ["Price", "Day"],
	"officials": [],                      # an empty office has no figures; checked by _named below
	"business": ["Sector", "Level", "Staff", "Wage", "Profit", "Cash", "Debt", "Owner"],
	"news": []}

## An open economy window showing page `id`, laid out.
## `market`: figures laid over the made-up market's.
func _econ(t, vp: Vector2i, id: String, market := {}) -> Array:
	var pair: Array = EU.new()._phone_screen(t, Vector2(vp), "big")
	if not market.is_empty():
		var f: Dictionary = EU.Fake.make("big")
		(f.market as Dictionary).merge(market, true)
		pair[1].use_fake(f)
	pair[1].open(null)
	pair[1].show_page(id)
	_lay_econ(pair[1])
	return pair

static func _lay_econ(e) -> void:
	Look.lay(e.root)
	e.fit_phone()
	Look.lay(e.root)

## The page's table rows on show: list buttons, or the News page's plain rows.
static func _rows_of(page: Control) -> Array:
	var out: Array = []
	if page.page_id == "news":
		return page.list.get_children().filter(func(c): return c is HBoxContainer)
	for b: Button in page.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and ["Price_", "Stock_", "Money_", "Role_", "Firm_"].any(func(p): return String(b.name).begins_with(p)):
			out.append(b)
	return out

static func _words(row: Control) -> Array:
	return Look.leaves(row).filter(func(c): return c is Label).map(func(c): return (c as Label).text)

func scene_test_pt_economy_rows_are_cards_on_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	for id: String in NAMES:
		var desk: Array = _econ(t, Vector2i(1280, 720), id)
		var said := {}
		for row: Control in _rows_of(desk[1].pages[id]):
			said[_key_of(row)] = _words(row)
		desk[0].free()
		for vp: Vector2i in UPRIGHT:
			var pair: Array = _econ(t, vp, id)
			var e = pair[1]
			var what := "%s economy %s" % [vp, id]
			var rows := _rows_of(e.pages[id])
			t.check(e.tab_shown(id) and rows.size() >= 3 and rows.size() == said.size(), "%s: %d rows (%d on a desktop)" % [what, rows.size(), said.size()])
			var lost: Array = []
			var nameless: Array = []
			var tall: Array = []
			var at := {}
			for row: Control in rows:
				var words := _words(row)
				for w in said.get(_key_of(row), ["(no such row)"]):
					if w != "-" and not w in words:
						lost.append("%s: '%s'" % [row.name, w])
				for n in NAMES[id]:
					if not n in words:
						nameless.append("%s: %s" % [row.name, n])
				for l: Label in Look.leaves(row):
					if l.get_line_count() > 1 and Look.text_w(l, l.text) < vp.x * 0.35:
						tall.append(Look.say(l))
					if l.text in NAMES[id]:
						at[l.text] = (at.get(l.text, {}) as Dictionary).merged({snappedf(l.get_global_rect().position.x, 1.0): true})
			_none(t, lost, what + ": every figure of the desktop row is there")
			_none(t, nameless, what + ": every figure has its name")
			_none(t, tall, what + ": a short text stands on one line")
			for n in at:
				t.check((at[n] as Dictionary).size() == 1, "%s: '%s' stands at one place in every row: %s" % [what, n, at[n].keys()])
			GP.new()._looks_right(t, e.panel, vp, what)
			pair[0].free()
	GameTheme.ui_scale = was

## A row's name; a News row has none, its place in the list tells it.
static func _key_of(row: Control) -> String:
	return String(row.name) if row is Button else "%d" % row.get_index()

func scene_test_pt_economy_last_row_and_close_can_be_pressed(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(640, 360)]:
		for id: String in NAMES:
			var pair: Array = _econ(t, vp, id)
			var e = pair[1]
			var what := "%s economy %s" % [vp, id]
			var rows := _rows_of(e.pages[id])
			var b: Control = e.pages[id].filter_buttons[1] if id == "news" else rows[-1]
			_press_in(t, pair[0], e, b, what + ", last row")
			t.check((b as Button).button_pressed, "%s: %s is picked" % [what, b.name])
			if id == "business":
				_press_in(t, pair[0], e, e.pages[id].head_btns["cash"], what + ", sort by cash")
				rows = _rows_of(e.pages[id])
				t.check(rows.size() >= 3 and e.pages[id].get_combined_minimum_size().x <= e.phone_page_w() + 0.5, what + ": sorted rows fit at once")
			if id == "news":
				t.check(e.pages[id].filter == 1 and e.pages[id].get_combined_minimum_size().x <= e.phone_page_w() + 0.5, what + ": the filtered rows fit at once")
			if e.close_btn.visible:
				_press_in(t, pair[0], e, e.close_btn, what + ", Close")
				t.check(not e.is_open(), what + ": Close closes it")
			pair[0].free()
	GameTheme.ui_scale = was

## Scrolls to `b` in every list it stands in (the phone's page, or a list of the desktop page: 640 px is wide enough for
## that one), then clicks what those lists and the window show of it.
func _press_in(t, sv: SubViewport, e, b: Control, what: String) -> void:
	var lists: Array = []
	var p := b.get_parent()
	while p is Control:
		if p is ScrollContainer:
			lists.append(p)
		p = p.get_parent()
	for list: ScrollContainer in lists:
		list.ensure_control_visible(b)
		Look.lay(e.root)
	var sees := Rect2(Vector2.ZERO, Vector2(sv.size))
	for list: ScrollContainer in lists:
		sees = sees.intersection(list.get_global_rect())
	var r := b.get_global_rect().intersection(sees)
	t.check(r.size.y >= minf(b.size.y, sees.size.y) - 1.0 and r.size.x >= b.size.x - 1.0, "%s: whole on the screen: %s of %s" % [what, r, b.get_global_rect()])
	Rig.click_at(sv, r.get_center())
	Look.lay(e.root)

## New figures (one set an hour) leave the page where the player scrolled it; another tab starts at its top.
func scene_test_pt_economy_new_figures_keep_the_scroll(t) -> void:
	var was := GameTheme.ui_scale
	var pair: Array = _econ(t, UPRIGHT[0], "prices")
	var e = pair[1]
	e.page_scroll.scroll_vertical = 200
	var at: int = e.page_scroll.scroll_vertical
	t.check(at > 100, "the page scrolls (%d)" % at)
	e.use_fake(EU.Fake.make("big"))
	_lay_econ(e)
	t.check(e.page_scroll.scroll_vertical == at, "new figures: still at %d, was %d" % [e.page_scroll.scroll_vertical, at])
	e.show_page("news")
	t.check(e.page_scroll.scroll_vertical == 0, "another tab starts at the top")
	pair[0].free()
	GameTheme.ui_scale = was

## Cards on a phone, then a wide window: every word and button where a window that was never narrow has it.
func scene_test_pt_economy_wide_again_is_the_desktop_page(t) -> void:
	var was := GameTheme.ui_scale
	for id: String in NAMES:
		var got: Array = []
		for first: Vector2i in [Vector2i(1280, 720), UPRIGHT[0]]:
			var pair: Array = _econ(t, first, id)
			var e = pair[1]
			GameTheme.ui_scale = 2
			e.root.theme = GameTheme.get_theme(2)
			GameTheme.rescale_tree(e.root)
			pair[0].size = Vector2i(1280, 720)
			e._rescale()      # the game's scale watcher calls it a frame after the window opens
			e.show_page(id)
			Look.lay(e.root)
			t.check(not e.phone and not EconPhone.touched(e.pages[id]), "%s from %s: no phone change left" % [id, first])
			got.append(Look.leaves(e.pages[id]).map(func(c): return [String(c.get("text")), c.get_global_rect()]))
			pair[0].free()
		var off: Array = []
		for i in mini(got[0].size(), got[1].size()):
			if got[0][i] != got[1][i]:
				off.append("%s was %s" % [got[1][i], got[0][i]])
		t.check(got[0].size() == got[1].size() and off.is_empty(), "%s: as on a desktop (%d and %d): %s" % [id, got[0].size(), got[1].size(), off.slice(0, 4)])
	GameTheme.ui_scale = was

## Lane v033-join: the Overview's Latest on a phone: a story stands beside its own date, whole, and the next date under it.
## The window made wide again has the desktop's lines back.
func scene_test_pt_latest_dates_stand_by_their_stories(t) -> void:
	var was := GameTheme.ui_scale
	var said: Array = []
	for vp: Vector2i in [Vector2i(1280, 720)] + UPRIGHT + [Vector2i(320, 568)]:
		var pair: Array = _econ(t, vp, "overview")
		var e = pair[1]
		var rows: Array = e.pages.overview.news_rows
		if vp.x == 1280:
			said = rows.map(func(r): return [r.text.text, r.row.visible])
			pair[0].free()
			continue
		var foot := -1.0
		var dated := 0
		var long := 0
		for r: Dictionary in rows:
			if r.when.text == "":
				continue
			dated += 1
			var d: Rect2 = r.when.get_global_rect()
			var x: Rect2 = r.text.get_global_rect()
			long += int(r.text.get_line_count() > 1)
			var what := "%s '%s' %s, story %s" % [vp, r.when.text, d, x]
			t.check(r.row.is_visible_in_tree() and d.end.x <= x.position.x + 0.5 and absf(d.position.y - x.position.y) < 2.0, what + ": side by side")
			t.check(d.position.y >= foot - 0.5 and x.end.x <= vp.x, what + ": under the one before (%.0f), in the window" % foot)
			t.check(not r.text.text.contains("\n") and r.text.text == GameTheme.note_text(r.text), what + ": whole, no break by hand")
			foot = x.end.y
		t.check(dated >= 2 and (long >= 1 or vp.x > 360), "%s: %d dated stories, %d of more than one line" % [vp, dated, long])
		GP.new()._looks_right(t, e.panel, vp, "%s economy overview" % vp)
		GameTheme.ui_scale = 2
		e.root.theme = GameTheme.get_theme(2)
		GameTheme.rescale_tree(e.root)
		pair[0].size = Vector2i(1280, 720)
		e._rescale()
		Look.lay(e.root)
		var now: Array = rows.map(func(r): return [r.text.text, r.row.visible])
		t.check(now == said, "%s, wide again: %s, on a desktop %s" % [vp, now, said])
		pair[0].free()
	GameTheme.ui_scale = was

# --- The economy window's charts ----------------------------------------------------------------------------------

## A daily close for every good on every kept day.
static func _closes() -> Dictionary:
	var ph: Array = []
	for i in DE.PH_DAYS * DE.G:
		ph.append(900 + (i / DE.G * 7) % 11 * 60)
	return {"ph": ph, "ph_head": 0, "ph_n": DE.PH_DAYS}

## The two numbers of a chart lie neither over each other nor over its line.
func scene_test_pt_chart_numbers_lie_beside_the_line(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in UPRIGHT:
		for id: String in ["overview", "prices", "freight", "exchange"]:
			var pair: Array = _econ(t, vp, id, _closes())
			var seen := 0
			for lo: Label in pair[1].pages[id].find_children("AxisLo", "Label", true, false):
				var ch = lo.get_parent()
				var hi: Label = ch.get_node("AxisHi")
				if not lo.is_visible_in_tree() or ch._tex == null:
					continue
				seen += 1
				var what := "%s economy %s, %s" % [vp, id, ch.get_parent().get_path_to(ch)]
				t.check(not hi.get_global_rect().intersects(lo.get_global_rect()), "%s: the numbers stand apart: %s and %s" % [what, hi.get_global_rect(), lo.get_global_rect()])
				if ch.has_method("_numbers_w"):
					t.check(ch._left > 0 and ch._left == ch._numbers_w(), "%s: drawn with room for the numbers as they are now (%d, wanted %d)" % [what, ch._left, ch._numbers_w()])
				ch._tex = null      # without a screen a picture's update is not kept: get_image() would give the first one
				ch._redraw()
				var img: Image = ch._tex.get_image()
				var line: Array = ch.colors.map(func(c): return (c as Color).to_html(false))
				var k: Vector2 = Vector2(img.get_size()) / ch.size
				var under := 0
				for l: Label in [hi, lo]:
					var r := Rect2i(Rect2(l.position * k, l.size * k)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
					for y in range(r.position.y, r.end.y):
						for x in range(r.position.x, r.end.x):
							if img.get_pixel(x, y).to_html(false) in line:
								under += 1
				t.check(under == 0, "%s: no line under a number (%d px)" % [what, under])
			t.check(seen > 0, "%s economy %s: has a chart with numbers (%d)" % [vp, id, seen])
			pair[0].free()
	GameTheme.ui_scale = was

## 1024x768: the Exchange has one column, and it takes the whole page; header and rows still line up. Every other window
## has the widths it always had, also after this one.
func scene_test_pt_exchange_uses_the_width_at_1024(t) -> void:
	var was := GameTheme.ui_scale
	var fresh := {}
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(393, 852)]:
		var one: Array = _econ(t, vp, "exchange")
		fresh[vp] = _exchange_widths(one[1])
		one[0].free()
	for vp: Vector2i in [Vector2i(1024, 768), Vector2i(568, 320)]:
		var pair: Array = _econ(t, vp, "exchange")
		var e = pair[1]
		var pg = e.pages["exchange"]
		var end: float = pg.global_position.x + e.phone_page_w()
		var k := float(GameTheme.ui_scale)
		t.check(e.phone and not e._tight and pg.rows.size() > 3, "%s: one column, %d companies" % [vp, pg.rows.size()])
		for c: Control in [pg.idx_chart, pg.list, pg.d_chart]:
			var gap := end - c.get_global_rect().end.x
			t.check(gap >= -0.5 and gap <= 12.0 * k, "%s: %s ends %d px from the page's edge" % [vp, c.name, gap])
		var bad := []
		var head: Array = pg.heads[pg.list].get_children().slice(1)
		for fid in pg.rows:
			for i in head.size():
				var a: Rect2 = head[i].get_global_rect()
				var b: Rect2 = pg.rows[fid].cells[i].get_global_rect()
				if absf(a.position.x - b.position.x) > 0.5 or absf(a.size.x - b.size.x) > 0.5 or b.end.x > end:
					bad.append([fid, i, a, b])
		_none(t, bad, "%s: header and rows line up" % vp)
		t.check(pg.idx_chart._tex.get_image().get_width() == pg.idx_chart.art_size.x, "%s: the index is drawn at its width" % vp)
		for to: Vector2i in fresh:
			pair[0].size = to
			GameTheme.ui_scale = GameTheme.scale_for(Vector2(to))
			GameTheme.rescale_tree(e.root)
			e._relayout()
			_lay_econ(e)
			var now := _exchange_widths(e)
			t.check(now == fresh[to], "from %s to %s: the widths of a fresh window: %s, wanted %s" % [vp, to, now, fresh[to]])
		pair[0].free()
	GameTheme.ui_scale = was

static func _exchange_widths(e) -> Array:
	var pg = e.pages["exchange"]
	var out: Array = [pg.idx_chart.art_size, pg.d_chart.art_size, pg.idx_chart.custom_minimum_size.x]
	for cell in pg.rows.values()[0].cells:
		out.append(cell.custom_minimum_size.x)
	return out

# --- The economy window's tabs and words --------------------------------------------------------------------------

## The last line of tabs holds more than one tab, and no word of any page is broken.
func scene_test_pt_no_tab_alone_and_no_broken_word(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in UPRIGHT:
		var pair: Array = _econ(t, vp, "overview")
		var e = pair[1]
		var lines := {}
		for b: Button in e.tabs_grid.get_children().filter(func(c): return c.visible):
			var y := snappedf(b.get_global_rect().position.y, 1.0)
			lines[y] = int(lines.get(y, 0)) + 1
		t.check(lines.size() > 1 and lines[lines.keys().max()] > 1, "%s: tabs on each line: %s" % [vp, lines.values()])
		for pg in e.PAGES:
			var id := String(pg[0])
			if not e.tab_shown(id):
				continue
			e.show_page(id)
			_lay_econ(e)
			_none(t, Look.broken(e.panel), "%s economy %s: no word broken" % [vp, id])
		pair[0].free()
	GameTheme.ui_scale = was

# --- Names on the map beside an open panel ------------------------------------------------------------------------

## A shelter on any free ground near the hero: its id, 0 when there is none.
static func shelter(m) -> int:
	var col = m.my_colony()
	col.stock[0] = maxi(int(col.stock[0]), 5000)
	var h: Vector2i = m.my_hero_tile()
	for i in 1600:
		var at := Vector2i(posmod(h.x - 20 + i % 40, Defs.WORLD_W), h.y - 20 + i / 40)
		if col.placement_error("shelter", at.x, at.y) == "":
			return col.place("shelter", at.x, at.y)
	return 0

## Only these places on the map: [[tile, name], ...].
static func _places(m, list: Array) -> void:
	var ex = m.wp_markers._ex(m.sim)
	ex.waypoints.clear()
	for i in list.size():
		var at: Vector2i = list[i][0]
		ex.waypoints.append({"id": 900 + i, "x": posmod(at.x, Defs.WORLD_W), "y": at.y, "name": list[i][1], "color": 2, "hidden": false, "auto": ""})
	ex.version += 1

## The tile drawn at `p` (screen px); the hero stands in the middle of the window.
static func _tile_at(m, p: Vector2) -> Vector2i:
	var ppt: float = Defs.TILE_PX * m.zoom
	return m.sim.hero_tile() + Vector2i(((p - m.get_viewport().get_visible_rect().size * 0.5) / ppt).round())

## Three places whose names reach over the open panel's near edge (for the pictures).
static func names_at_the_edge(m) -> void:
	var r: Rect2 = m.hud_colony.panel.get_global_rect()
	var list := []
	for i in 3:
		var p := Vector2(r.position.x - 6.0, r.position.y + r.size.y * (0.2 + 0.3 * i))
		if r.position.x < r.size.x * 0.4:             # an upright phone: the panel goes right across
			p = Vector2(r.position.x + r.size.x * (0.2 + 0.3 * i), r.position.y - 8.0)
		list.append([_tile_at(m, p), ["Capital", "Iron hills", "Old harbour"][i]])
	_places(m, list)

func _with_panel(t, vp: Vector2i):
	var n3 = N3.new()
	var m = n3._main_at(t, vp)
	var id := shelter(m)
	t.check(id > 0, "%s: a shelter near the hero" % vp)
	m.select_building(id)
	for i in 4:
		m.hud_colony.refresh(m.sim, id)
		Rig.settle(m)
		n3._lay(m.hud_colony.root)
	t.check(m.hud_colony.panel.is_visible_in_tree() and m.hud_colony.panel.get_global_rect().has_area(), "%s: the building's panel is open" % vp)
	return m

## A place is put on every tile round and under the panel in turn: no name or distance is cut by the panel or the small map.
func scene_test_pt_map_names_keep_off_the_side_panels(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(640, 360), Vector2i(960, 540), Vector2i(393, 852)]:
		var m = _with_panel(t, vp)
		var mk = m.wp_markers
		var sides: Array = m.hud_colony.side_rects()
		var r: Rect2 = sides[0]
		var a := _tile_at(m, r.position) - Vector2i(4, 3)
		var b := _tile_at(m, r.end) + Vector2i(4, 3)
		var pin: Vector2 = Vector2(mk.PIN_W, mk.PIN_H) * mk.pin_scale()
		var words := 0
		var bad := []
		for y in range(a.y, b.y + 1):
			for x in range(a.x, b.x + 1):
				_places(m, [[Vector2i(x, y), "Capital"]])
				mk._process(0.016)
				mk.dry = true
				mk._draw_markers()
				for w: Rect2 in mk.mark_rects():
					if w.size.is_equal_approx(pin):
						continue
					words += 1
					for s: Rect2 in sides:
						if w.intersects(s):
							bad.append("%s cut by %s" % [Rect2i(w), Rect2i(s)])
		_none(t, bad, "%s: %d of %d names and distances under a panel" % [vp, bad.size(), words])
		t.check(words >= 20, "%s: names were drawn (%d)" % [vp, words])
		m.get_parent().queue_free()
	GameTheme.ui_scale = was

## Nothing changed = nothing drawn again; the panel closing draws the names once more.
func scene_test_pt_map_names_cost_nothing_while_nothing_changes(t) -> void:
	var was := GameTheme.ui_scale
	var m = _with_panel(t, Vector2i(640, 360))
	var mk = m.wp_markers
	names_at_the_edge(m)
	mk._process(0.016)
	var n: int = mk.requests
	for i in 5:
		mk._process(0.016)
	t.check(mk.requests == n, "the panel stays open: %d more drawings" % (mk.requests - n))
	m.hud_colony.panel.visible = false
	for i in 5:
		mk._process(0.016)
	t.check(mk.requests == n + 1, "the panel closed: %d more drawings, 1 wanted" % (mk.requests - n))
	m.get_parent().queue_free()
	GameTheme.ui_scale = was

func scene_test_pt_map_names_on_a_desktop_stay_as_they_were(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1024, 768), Vector2i(1280, 720)]:
		var m = _with_panel(t, vp)
		t.check(not m.hud_colony.side_rects().is_empty() and m.wp_markers.panel_rects().is_empty(), "%s: no panel counts" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = was

func test_pt_courier_label_slides_beside_a_panel(t) -> void:
	var CL = load("res://game/courier_layer.gd")      # not preload: the red proof runs this file on the old one
	var box := Rect2(300, 100, 200, 20)
	var gap: float = CL.LABEL_GAP
	t.check(CL.label_slide(box, [], 900.0) == 0.0 and CL.label_slide(box, [Rect2(600, 0, 200, 400)], 900.0) == 0.0, "clear of the panel: not moved")
	t.check(is_equal_approx(CL.label_slide(box, [Rect2(450, 0, 200, 400)], 900.0), -50.0 - gap), "cut at its right end: goes left")
	t.check(is_equal_approx(CL.label_slide(box, [Rect2(0, 0, 340, 400)], 900.0), 40.0 + gap), "cut at its left end: goes right")
	t.check(is_nan(CL.label_slide(box, [Rect2(350, 0, 200, 400)], 900.0)), "more than half under it: left out")
	t.check(is_nan(CL.label_slide(Rect2(10, 100, 200, 20), [Rect2(160, 0, 200, 400)], 900.0)), "no room beside the window's edge: left out")

class Host extends RefCounted:
	var root

class Spot extends RefCounted:
	var origin_x := 0.0
	var origin_y := 0.0

class SidePanels extends RefCounted:
	var list: Array = []
	func panel_rects() -> Array:
		return list

class FakeMain extends RefCounted:
	var sim
	var ysort
	var chunks := Spot.new()
	var zoom := 1.0
	var net = null
	var mouse_override = null
	var wp_markers := SidePanels.new()

func scene_test_pt_courier_label_is_not_cut_by_a_panel(t) -> void:
	var CL = load("res://game/courier_layer.gd")
	var cv = CV.new()
	var host := Host.new()
	var sv := SubViewport.new()
	sv.size = Vector2i(900, 540)
	t.root.add_child(sv)
	host.root = sv
	var s = CV._sim()
	CL.letters_override = CV._letters(s, [CV._courier(s, 1, 0, 1, 14, 20)])
	var made: Array = cv._make(host, s, 2)
	var layer = made[0]
	var cam := Vector2(20, 20) * float(Defs.TILE_PX)
	var m := FakeMain.new()
	m.sim = s
	m.ysort = made[1]
	m.chunks.origin_x = cam.x - 450.0
	m.chunks.origin_y = cam.y - 270.0
	layer.main = m
	layer.avoid_override = []
	layer.update_view(cam.x, cam.y, CV.VP, 1.0)
	t.check(layer.label_count() == 1, "the courier has its label (%d)" % layer.label_count())
	var spot: Rect2 = layer.label_rect(0)
	t.check(Rect2(0, 0, 900, 540).encloses(spot), "it stands in the window: %s" % spot)
	var side := Rect2(spot.end.x - spot.size.x * 0.3, spot.position.y - 100.0, 300.0, 300.0)
	m.wp_markers.list = [side]
	layer.update_view(cam.x, cam.y, CV.VP, 1.0)
	t.check(layer.label_count() == 1 and not layer.label_rect(0).intersects(side), "the panel's edge does not cut it: %s, panel %s" % [layer.label_rect(0), side])
	m.wp_markers.list = [Rect2(spot.position.x + spot.size.x * 0.3, side.position.y, 300.0, 300.0)]
	layer.update_view(cam.x, cam.y, CV.VP, 1.0)
	t.check(layer.label_count() == 0 and layer.shown(1), "most of it under the panel: no words, the courier walks on (%d)" % layer.label_count())
	layer.avoid_override = null
	CL.letters_override = null
	sv.queue_free()

# --- The People page's foot ---------------------------------------------------------------------------------------

const MARKET := "Day 2 13:03 Family market: food short (families wanted 110, offered 0); planks short (families wanted 40, offered 3)."

## The last two lines of the town's log are whole on a phone; a wide window keeps its one line each, also after a phone.
func scene_test_pt_people_foot_lines_are_whole(t) -> void:
	var was := GameTheme.ui_scale
	var n3 = N3.new()
	for vp: Vector2i in UPRIGHT:
		var m = n3._main_at(t, vp)
		var p = m.cit_ui.people
		var see := func() -> void:
			for i in 6:
				Rig.settle(m)
				p._fit()
				n3._lay(p.root)
		p.open()
		see.call()
		var l: Label = p.log_label
		l.text = "%s\n%s" % [MARKET, MARKET]
		see.call()
		var f: Font = l.get_theme_font(&"font")
		var need := f.get_string_size(MARKET, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
		t.check(need > l.size.x, "%s: the line is longer than the page (%d, %d)" % [vp, need, l.size.x])
		t.check(l.autowrap_mode != TextServer.AUTOWRAP_OFF and not l.clip_text, "%s: the foot goes on to another line" % vp)
		t.check(l.get_visible_line_count() == l.get_line_count() and l.size.y + 0.5 >= l.get_minimum_size().y, "%s: every line shows (%d of %d)" % [vp, l.get_visible_line_count(), l.get_line_count()])
		var r: Rect2 = p.panel.get_global_rect()
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(r) and r.encloses(l.get_global_rect()), "%s: the page %s is on the screen with its foot %s" % [vp, Rect2i(r), Rect2i(l.get_global_rect())])
		t.check(not r.intersects(m.menu_bar.bar_rect()), "%s: the page %s is off the bar %s" % [vp, Rect2i(r), Rect2i(m.menu_bar.bar_rect())])
		for wide: Vector2i in [Vector2i(1024, 768), Vector2i(1280, 720)]:
			n3._resize(m, wide)
			see.call()
			t.check(l.autowrap_mode == TextServer.AUTOWRAP_OFF and l.clip_text and l.custom_minimum_size == Vector2(p._page_w() - 16.0, 18.0) * GameTheme.ui_scale,
				"%s after %s: the desktop foot (%s)" % [wide, vp, l.custom_minimum_size])
		m.get_parent().queue_free()
	GameTheme.ui_scale = was
