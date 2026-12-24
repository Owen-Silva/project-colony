extends RefCounted
## Lane look-fix (research look-1223): display faults a player reads as broken. One block per fix group: news lines, changes
## that read as 0, where messages stand, the storage banner, cut text, small ones. Rects and words, no pictures.

const DE = preload("res://sim/econ/defs_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const PageNews = preload("res://ui/econ/page_news.gd")

func _econ():
	var host = Host.new(7, 2000)
	var e = Econ.new()
	e.charter(host.colony.econ_charter_input(), 0)
	return e

func _rec(kind: int, subject: int, mag: int, a: int, b: int, cause := 0) -> Dictionary:
	return {"kind": kind, "subject": subject, "cause": cause, "mag_bp": mag, "a": a, "b": b}

func _screen(t, snap: Dictionary):
	var s = EconScreen.new()
	t.root.add_child(s)
	s.use_fake(snap)
	s.open(null)
	return s

func _drop(t, s) -> void:
	t.root.remove_child(s)
	s.free()

# --- 1. News lines -------------------------------------------------------------------------------------------------

func test_g1_share_deals_read_as_deals(t) -> void:
	var e = _econ()
	var fid: int = e.firms.create("sawmill", 0, DE.ACC_HH + DE.Cls.OWN)
	var sold: String = e.news.text_of(_rec(DE.NewsKind.CONTROL_STAKE, fid, -4000, 0, -120000))
	t.check(sold.begins_with("The state sold its shares in") and not sold.contains("-") and not sold.contains("0%"), "a full sale: '%s'" % sold)
	var part: String = e.news.text_of(_rec(DE.NewsKind.CONTROL_STAKE, fid, -1000, 3000, -120000))
	t.check(part.begins_with("The state sold shares in") and part.contains("30%") and not part.contains("-"), "a part sale: '%s'" % part)
	var buy: String = e.news.text_of(_rec(DE.NewsKind.CONTROL_STAKE, fid, 3000, 3000, 120000))
	t.check(buy.begins_with("The state bought shares in") and buy.contains("30%"), "a buy: '%s'" % buy)

func test_g1_exchange_official_and_buildings(t) -> void:
	var e = _econ()
	var none: String = e.news.text_of(_rec(DE.NewsKind.EXCHANGE_OPEN, 0, 0, 0, 0))
	t.check(none == "The stock exchange opened. No company is listed yet.", none)
	var one: String = e.news.text_of(_rec(DE.NewsKind.EXCHANGE_OPEN, 0, 0, 1, 0))
	t.check(one == "The stock exchange opened. One company is listed.", one)
	var off: String = e.news.text_of(_rec(DE.NewsKind.OFFICIAL_HIRED, 0, 0, 0, 5000))
	t.check(off.begins_with("A new ") and not off.contains(" is the new "), "an official with no name: '%s'" % off)
	for si in DE.SECTORS.size():
		var w: String = e.news._sector(si)
		t.check(not w in ["housing", "woodcutter", "forager", "butcher", "weaver", "mason", "builder"], "'a new %s' names no building" % w)

func test_g1_news_page_why_and_tag(t) -> void:
	var snap: Dictionary = Fake.make("boom")
	snap.news.items = [
		{"seq": 903, "h": 99, "kind": DE.NewsKind.EXCHANGE_OPEN, "subject": 0, "cause": 1,
			"mag_bp": 0, "a": 0, "b": 0, "text": "The stock exchange opened."},
		{"seq": 902, "h": 98, "kind": DE.NewsKind.RECESSION, "subject": 0, "cause": 11, "mag_bp": -300, "a": 0, "b": 0, "text": "A recession started."}]
	var s = _screen(t, snap)
	s.show_page("news")
	var pg = s.pages["news"]
	var rows: Array = pg.list.get_children().filter(func(c): return c is Control and not c.is_queued_for_deletion() and c.tooltip_text != "")
	t.check(rows.size() == 2, "two stories (%d)" % rows.size())
	var boxes := {}
	for r: Control in rows:
		var why: String = (r.get_child(3) as Label).text
		if r.tooltip_text.contains("stock exchange"):
			t.check(why == "-", "no made-up reason for the exchange opening: '%s'" % why)
		else:
			t.check(why.length() > 3, "a recession says why: '%s'" % why)
		var tag := r.get_child(1) as Label
		if tag.text == "BIG":
			boxes[(tag.get_theme_stylebox(&"normal") as StyleBoxFlat).bg_color] = true
	t.check(boxes.size() == 1, "every BIG tag has the one colour the footer names (%d colours)" % boxes.size())
	_drop(t, s)

# --- 2. Changes that read as 0 -------------------------------------------------------------------------------------

func test_g2_a_change_that_reads_as_zero(t) -> void:
	for bp in [-4, 4]:
		var x: String = EUI.pct_signed(bp)
		t.check(not x.contains("+") and not x.contains("-"), "%d bp has no sign: '%s'" % [bp, x])
		t.check(String(PageNews.magnitude(_rec(DE.NewsKind.PRICE_MOVE, 0, bp, 0, 0))[0]) == "", "news size of %d bp is empty" % bp)
	t.check(EUI.pct_signed(120) == "+1.2%" and EUI.pct_signed(-120) == "-1.2%", "a real change keeps its sign")
	var snap: Dictionary = Fake.make("boom")
	var s = _screen(t, snap)
	var ov = s.pages["overview"]
	for case in [["_chg_pts", [500, 503]], ["_chg_pts", [500, 497]], ["_chg_rel", [100000, 100030]], ["_chg_abs", [70, 70]]]:
		var c: Array = ov.call(case[0], {"k": case[1]}, "k")
		t.check(int(c[0]) == 0 and String(c[1]) == "no change", "%s %s says no change: %s" % [case[0], case[1], c])
	var up: Array = ov._chg_pts({"k": [500, 620]}, "k")
	t.check(int(up[0]) == 120 and String(up[1]) == "+1.2 pts", "a real rise still shows: %s" % [up])
	_drop(t, s)

# --- 3. Where messages stand ---------------------------------------------------------------------------------------

const LONG := "The town has a charter: the economy feeds people now. Set the unemployment benefit in Economy, Taxes & levers, instead of rations."

func scene_test_g3_messages_leave_titles_tabs_and_bars_free(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	var help = load("res://tests/test_toast_screens.gd").new()
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(393, 852)]:
		var m = help._main_at(t, vp)
		var k := float(GameTheme.ui_scale)
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		for w in help._windows(m):
			if vp.x < 480 and w[0] != "Government":
				continue
			var scr = w[1]
			(w[2] as Callable).call()
			m.hud.toast(LONG)
			help._settle(m, scr)
			var tr: Rect2 = m.hud.toast_box.get_global_rect()
			print("SAY g3 %s %s: toast %s over %s" % [vp, w[0], tr, m.hud.toast_over])
			t.check(m.hud.toast_box.visible and view.encloses(tr), "%s %s: the message is on screen %s" % [vp, w[0], tr])
			var off: Array = []
			if w[0] == "Government":
				off = [scr.tabs, scr.title, scr.econ_header_button]
			elif w[0] == "Economy":
				off = [scr.tabs, scr.title, scr.date_label]
			for c: Control in off:
				if c.is_visible_in_tree():
					t.check(not tr.intersects(c.get_global_rect()), "%s %s: the message %s hides %s %s" % [vp, w[0], tr, c.name, c.get_global_rect()])
			for x: Button in scr.panel.find_children("*", "Button", true, false):
				if x.is_visible_in_tree() and (x.name.to_lower().contains("close") or x.text.to_lower() in ["x", "close"]):
					t.check(not tr.intersects(x.get_global_rect()), "%s %s: the message %s hides the close button %s" % [vp, w[0], tr, x.get_global_rect()])
			scr.close()
		# no window: off the bars at the top and the Health and Pack bars, and never a bar right across the game
		for card in [false, true]:
			var bid := 0
			if card:                                     # a building panel on the right, as when Add crew is pressed
				for b in m.sim.colony.buildings:
					bid = int(b.id)
					break
				if bid > 0:
					m.hud_colony.show_building(m.sim, bid)
			m.hud.toast(LONG)
			help._settle(m, m.cit_ui.gov)
			var r: Rect2 = m.hud.toast_box.get_global_rect()
			print("SAY g3 %s no window, panel %s: toast %s" % [vp, card and bid > 0, r])
			t.check(view.encloses(r), "%s: on screen %s" % [vp, r])
			t.check(r.size.x <= 330.0 * k, "%s: a sensible width, %s" % [vp, r])
			if vp.x >= 480:
				for o: Rect2 in m.hud_colony.bottom_rects():
					t.check(not r.intersects(o), "%s: the message %s keeps off Health and Pack %s" % [vp, r, o])
			t.check(not r.intersects(m.hud_colony.top_rect()), "%s: and the resource bar" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func test_g3_no_pay_words(t) -> void:
	var BC = load("res://ui/bldg_crew.gd")
	for w: String in [BC.JOINS_NO_PAY, BC.NO_HIRE_PAY]:
		t.check(not w.contains("0 meals") and w.contains("pay") and w.contains("Government (G)"), "no pay, said plainly: '%s'" % w)

# --- 4. The red storage box ----------------------------------------------------------------------------------------

func scene_test_g4_storage_box_holds_its_button(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	const Defs = preload("res://sim/defs.gd")
	var keep: int = GameTheme.ui_scale
	var help = load("res://tests/test_toast_screens.gd").new()
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(393, 852)]:
		var m = help._main_at(t, vp)
		var c = m.sim.colony
		c.stock[Defs.Res.LOGS] += 215000
		var bid := 0
		for b in c.buildings:
			bid = int(b.id)
			break
		for open in [false, true]:
			if open and bid > 0 and vp.x > 480:
				m.hud_colony.show_building(m.sim, bid)
				m.hud_colony._place_panel()
			m.hud_survival.refresh(m.sim)
			var bn: Control = m.hud_survival.banner
			t.check(bn.visible, "%s: the box is up" % vp)
			m.hud_survival._place_banner(true)
			var box := Rect2(bn.position, bn.size)       # as placed, before any later layout
			# the label's own line count at the width it stands at
			var lab: Label = m.hud_survival.banner_label
			help._sort(m.hud_survival.root)
			var need := bn.get_combined_minimum_size()
			var btn: Rect2 = m.hud_survival.banner_button.get_global_rect()
			print("SAY g4 %s panel %s: box %s need %s button %s lines %d" % [vp, open, box, need, btn, lab.get_line_count()])
			t.check(box.size.y >= need.y - 0.5, "%s panel %s: the box %s is as tall as its lines %s" % [vp, open, box, need])
			t.check(Rect2(bn.global_position, box.size).encloses(btn), "%s panel %s: Place storage %s is inside %s" % [vp, open, btn, box])
			t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(box), "%s panel %s: on screen %s" % [vp, open, box])
			t.check(lab.text.contains("k/") and not lab.text.contains("2150"), "%s: numbers as the top bar: %s" % [vp, lab.text])
		m.overview.open(m.sim)
		t.check(m.overview.values["Stored"].text.contains("k / "), "Stored as the top bar: %s" % m.overview.values["Stored"].text)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Lane nits-2: a store building's own line and the plain status line say it as the top bar does ("215.4k", not "215382").
func test_g4_storage_line_is_short(t) -> void:
	const Defs = preload("res://sim/defs.gd")
	const ColonyHud = preload("res://ui/colony_hud.gd")
	var s = load("res://sim/sim.gd").new()
	s.new_game(4242)
	var c = s.colony
	var b := {}
	for q in c.buildings:
		if Defs.BUILDINGS[q.kind].has("store"):
			b = q
			break
	t.check(not b.is_empty(), "the colony has a store building")
	if b.is_empty():
		return
	for n: int in [0, 215000]:
		c.stock[Defs.Res.LOGS] += n
		var want := "%s/%s" % [EUI.short(c.stock_total()), EUI.short(c.capacity())]
		var row: String = "\n".join(ColonyHud.building_lines(s, b))
		t.check(row.contains("Colony storage: " + want), "the building says %s: %s" % [want, row])
		t.check(ColonyHud.status_text(c).contains("Storage " + want), "the status line says %s: %s" % [want, ColonyHud.status_text(c)])

# --- 5. Cut text ---------------------------------------------------------------------------------------------------

func scene_test_g5_buildings_table_shows_its_last_column(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	var help = load("res://tests/test_toast_screens.gd").new()
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var m = help._main_at(t, vp)
		for r in m.sim.colony.stock.size():
			m.sim.colony.stock[r] += 2000 + r
		var ov = m.overview
		ov.open(m.sim)
		for i in 4:
			ov.refresh(m.sim)
			ov._fit()
			help._sort(ov.root)
		var body: Rect2 = ov.body.get_global_rect()
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var last := 0.0
		for c: Control in ov._bld_grid.get_children():
			if c.is_visible_in_tree():
				last = maxf(last, c.get_global_rect().end.x)
		print("SAY g5 overview %s: body %s last column ends %d, stock grid %d wide" % [vp, body, last, ov._stock_grid.columns])
		t.check(last > 0.0 and last <= body.end.x + 0.5, "%s: the last Buildings column ends at %d, the window's inside at %d" % [vp, last, body.end.x])
		t.check(view.encloses(ov.panel.get_global_rect()), "%s: the panel %s is on screen" % [vp, ov.panel.get_global_rect()])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- nits-2: phones ------------------------------------------------------------------------------------------------

## Drawn at all: no hidden row above it.
func _drawn_alpha(c: Control) -> float:
	var a := 1.0
	var n: Node = c
	while n is Control:
		a *= (n as Control).modulate.a
		n = n.get_parent()
	return a

## The goods buttons on the Levers page of a phone: the page scrolls there, and at any place no button is cut.
func scene_test_g5_phone_levers_show_whole_buttons(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	var WR = load("res://ui/whole_rows.gd").new()
	var help = load("res://tests/test_econ_ui.gd").new()
	var both: Array = help._phone_screen(t, Vector2(393, 852), "boom")
	var s = both[1]
	s.open(null)
	s.show_page("levers")
	help._settle(s)
	var picks: Array = s.pages["levers"].find_children("Pick_*", "Button", true, false).filter(func(b): return b.is_visible_in_tree())   # freight never shows
	t.check(s.phone and picks.size() > 6, "the phone layout with its goods buttons (%d)" % picks.size())
	var top: int = int(s.page_scroll.get_v_scroll_bar().max_value - s.page_scroll.size.y)
	var cut := 0
	var hid := 0
	var part := 0
	var seen := 0
	for y in range(0, maxi(top, 0) + 1, 9):
		s.page_scroll.scroll_vertical = y
		help._settle(s)
		_drawn(WR)
		var view: Rect2 = s.page_scroll.get_global_rect().grow(0.6)
		for b: Button in picks:
			var r := b.get_global_rect()
			if not view.intersects(r):
				continue
			seen += 1
			if view.encloses(r):
				t.check(_drawn_alpha(b) > 0.0, "scrolled %d: %s fits and shows" % [y, b.name])
			elif r.position.y >= view.position.y:       # the bottom edge cuts it: it shows once 40 % of it does (lane edge-032)
				var share := (view.end.y - 0.6 - r.position.y) / r.size.y
				if share >= 0.42:
					t.check(_drawn_alpha(b) > 0.0, "scrolled %d: %s shows partly at the bottom" % [y, b.name])
					part += 1
				elif share <= 0.38:
					t.check(_drawn_alpha(b) == 0.0, "scrolled %d: %s waits, only %.2f of it would show" % [y, b.name, share])
			elif _drawn_alpha(b) > 0.0:
				cut += 1
				print("SAY g5 cut: scrolled %d: %s %s in %s" % [y, b.name, r, s.page_scroll.get_global_rect()])
			else:
				hid += 1
	print("SAY g5 phone levers: scroll 0..%d, %d seen, %d cut, %d waiting, %d partly" % [top, seen, cut, hid, part])
	# they stand at the end of the page: only its bottom edge cuts them (lane edge-032)
	t.check(seen > 0 and part > 0, "buttons were seen, and some showed partly at the bottom (%d, %d)" % [seen, part])
	t.check(cut == 0, "no goods button is cut at the page's edge (%d were)" % cut)
	both[0].queue_free()
	GameTheme.ui_scale = keep

## Every shown word and button under `n` that reaches past the window's sides.
func _past_sides(n: Node, w: float, out: Array) -> Array:
	for ch in n.get_children():
		if ch is CanvasItem and not (ch as CanvasItem).visible:
			continue
		if (ch is Label and (ch as Label).text != "") or ch is BaseButton:
			var r: Rect2 = (ch as Control).get_global_rect()
			if r.size.x > 0.0 and (r.position.x < -0.5 or r.end.x > w + 0.5):
				out.append("%s '%s' %s" % [ch.name, ch.text if "text" in ch else "", r])
		_past_sides(ch, w, out)
	return out

## A left click on a menu's button in the bar.
func _press_slot(m, id: String) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	m.menu_bar.slots[m.menus.slot_of(id)].gui_input.emit(click)

func scene_test_g5_phone_overview_and_government_fit_across(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	const EconPhone = preload("res://ui/econ/econ_phone.gd")
	var keep: int = GameTheme.ui_scale
	var help = load("res://tests/test_toast_screens.gd").new()
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		var m = help._main_at(t, vp)
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		for r in m.sim.colony.stock.size():
			m.sim.colony.stock[r] += 2000 + r
		var ov = m.overview
		_press_slot(m, "more")           # as a player opens it: More, then Overview
		t.check(m.menu_bar.more_open(), "%s: the More button opens its list" % vp)
		m.menu_bar.more_buttons["overview"].pressed.emit()
		t.check(ov.is_open(), "%s: More, Overview opens the Overview" % vp)
		for i in 5:
			ov.refresh(m.sim)
			help._sort(ov.root)
		var out: Array = _past_sides(ov.panel, vp.x, [])
		t.check(out.is_empty(), "%s Overview: nothing past the sides: %s" % [vp, out.slice(0, 5)])
		t.check(view.encloses(ov.panel.get_global_rect()), "%s Overview: the panel %s is on screen" % [vp, ov.panel.get_global_rect()])
		t.check(ov._bld_grid.columns == 4, "%s Overview: the Buildings table keeps its four columns" % vp)
		# nits-2b: a number that moves and still fits builds nothing again; a name too long for the phone does
		var fits: int = ov.phone_fits
		var cell: Node = ov._bld_grid.get_child(0)
		for i in 10:
			m.sim.colony.stock[0] += 1
			ov.refresh(m.sim)
			help._sort(ov.root)
		t.check(ov.phone_fits == fits, "%s Overview: ten refreshes worked the layout out %d times more" % [vp, ov.phone_fits - fits])
		t.check(ov._bld_grid.get_child(0) == cell, "%s Overview: the Buildings table was made again with the same numbers" % vp)
		ov._fill_buildings({"buildings": [{"kind": "a very long name of a building that no phone has room for on one line", "done": false}]})
		for i in 3:
			ov._fit()
			help._sort(ov.root)
		t.check(ov.phone_fits > fits, "%s Overview: a name too long for the phone is laid out again" % vp)
		out = _past_sides(ov.panel, vp.x, [])
		t.check(out.is_empty(), "%s Overview, long name: nothing past the sides: %s" % [vp, out.slice(0, 5)])
		ov.close()
		var gov = m.cit_ui.gov
		_press_slot(m, "economy")
		t.check(gov.is_open(), "%s: its button in the bar opens Government" % vp)
		for id: String in gov.pages:
			gov.show_tab(id)
			for i in 5:
				gov.refresh()
				help._sort(gov.root)
			out = _past_sides(gov.panel, vp.x, [])
			t.check(out.is_empty(), "%s Government %s: nothing past the sides: %s" % [vp, id, out.slice(0, 5)])
			t.check(view.encloses(gov.panel.get_global_rect()), "%s Government %s: the panel %s is on screen" % [vp, id, gov.panel.get_global_rect()])
		if vp.x == 393:             # the window is made wide: both are as they were
			m.get_parent().size = Vector2i(1000, 600)
			for sc in m.find_children("ThemeScaler", "", true, false):
				sc._check()
			ov.open(m.sim)
			ov._fit()
			gov._relayout()
			t.check(not ov.phone and not EconPhone.touched(ov.panel), "wide again: the Overview is the desktop one")
			t.check(not gov.phone and not EconPhone.touched(gov.panel) and gov.pages["laws"].get_parent().name == "Pages", "wide again: Government is the desktop one")
			t.check(gov.panel.custom_minimum_size == gov.PANEL_ART * float(GameTheme.ui_scale), "wide again: Government's size %s" % gov.panel.custom_minimum_size)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## nits-2d: 1024x768 is 512 art px wide: the Overview's phone page, with room for two cards side by side.
func scene_test_g5_small_window_overview_stands_two_cards_side_by_side(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	var help = load("res://tests/test_toast_screens.gd").new()
	var vp := Vector2i(1024, 768)
	var m = help._main_at(t, vp)
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	t.check(GameTheme.ui_scale == 2, "1024x768 is drawn at scale 2 (%d)" % GameTheme.ui_scale)
	var ov = m.overview
	ov.open(m.sim)
	for i in 5:
		ov.refresh(m.sim)
		help._sort(ov.root)
	t.check(ov.phone, "1024x768: the Overview takes its phone page")
	var people: Control = ov.values["People"]
	while people.get_parent() != null and not (people.get_parent() is HFlowContainer or people.get_parent() == ov._cards):
		people = people.get_parent()
	var stock: Control = ov._stock_box
	while stock.get_parent() != null and not (stock.get_parent() is HFlowContainer or stock.get_parent() == ov._cards):
		stock = stock.get_parent()
	var a := people.get_global_rect()
	var b := stock.get_global_rect()
	print("SAY g5 1024 overview: people %s stock %s cards %s" % [a, b, ov._cards.get_global_rect()])
	t.check(people != stock, "People and Stock stand in columns of their own")
	t.check(b.position.x >= a.end.x and absf(b.position.y - a.position.y) < 1.0, "Stock %s stands beside People %s, not below" % [b, a])
	var out: Array = _past_sides(ov.panel, vp.x, [])
	t.check(out.is_empty(), "1024x768 Overview: nothing past the sides: %s" % [out.slice(0, 5)])
	t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(ov.panel.get_global_rect()), "1024x768 Overview: the panel %s is on screen" % ov.panel.get_global_rect())
	var fits: int = ov.phone_fits
	for i in 5:
		ov.refresh(m.sim)
		help._sort(ov.root)
	t.check(ov.phone_fits == fits, "1024x768 Overview: five refreshes worked the layout out %d times more" % (ov.phone_fits - fits))
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The window at scale k, as the game sets it.
func _at_scale(s, k: int) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	GameTheme.ui_scale = k
	s.root.theme = GameTheme.get_theme(k)
	GameTheme.rescale_tree(s.root)

## One layout, as the engine runs it: the window takes its least size, every box sorts and says so, then the frame is drawn.
func _layout(n: Control, wr) -> void:
	n.get_minimum_size()   # a ScrollContainer learns how far it can scroll when its parent box asks this
	if n is PanelContainer:
		n.size = n.get_combined_minimum_size()
	for i in 2:                      # the second sort is for boxes whose size the first one changed
		_sort_all(n)
	_drawn(wr)

func _sort_all(n: Node) -> void:
	if n is ScrollContainer:         # its bar learns the list's length only when its least size is asked, which
		n.get_minimum_size()         # the engine does in an idle frame: without it the bar is 0 long and nothing scrolls
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
		n.sort_children.emit()
	for c in n.get_children():
		_sort_all(c)

func _drawn(wr) -> void:
	if wr.has_method("flush"):
		wr.flush()

func _shown(row: Control) -> bool:
	return row.modulate.a > 0.0

func scene_test_g5_no_half_rows(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	var WR = load("res://ui/whole_rows.gd").new()
	var help = load("res://tests/test_toast_screens.gd").new()
	# the levers: at rest and at any scroll place
	for k: int in [2, 3]:
		var s = _screen(t, Fake.make("boom"))
		_at_scale(s, k)
		s.show_page("levers")
		var pg = s.pages["levers"]
		_layout(s.panel, WR)
		var sc: ScrollContainer = pg.lever_scroll
		var list: Container = sc.get_child(0)
		# the brass "Run by" frame is drawn 2 art px past its box: the words under it start lower than that
		var brass: Control = pg.locks["tax"].row
		var under: Control = pg.tax_pending.get_parent()
		var air := under.get_global_rect().position.y - brass.get_global_rect().end.y
		t.check(brass.visible and air >= 2 * k, "scale %d: 'Income tax by class' starts %d px under the brass line, needs %d" % [k, air, 2 * k])
		var max_v := sc.get_v_scroll_bar().max_value - sc.size.y
		t.check(max_v > 20.0, "scale %d: the levers scroll (%d px)" % [k, max_v])
		for at: int in [0, 7, 19, 41]:
			sc.scroll_vertical = at
			_drawn(WR)
			t.check(WR.ok_deep(list), "scale %d, scrolled %d: no lever row is cut in half" % [k, at])
		var shown: int = WR.rows_deep(list).filter(func(r): return (r[0] as Control).modulate.a > 0.0).size()
		t.check(shown > 5, "scale %d: the rows are there (%d)" % [k, shown])
		_drop(t, s)
	# the Government lists: watched, and a list too short for its rows hides the cut one and shows it again
	var m = help._main_at(t, Vector2i(1280, 720))
	var gov = m.cit_ui.gov
	gov.open()
	for nm in ["roster_box", "pub_box", "sites_box", "prio_box", "petitions_box", "bounty_box", "stock_box"]:
		var box: Container = gov.get(nm)
		t.check(box != null and not box.sort_children.get_connections().is_empty(), "%s keeps its rows whole" % nm)
	m.get_parent().queue_free()
	var one := ScrollContainer.new()
	one.size = Vector2(100, 95)
	t.root.add_child(one)
	var v := VBoxContainer.new()
	v.add_theme_constant_override(&"separation", 0)
	one.add_child(v)
	WR.watch(v)
	for i in 6:
		var row := Control.new()
		row.custom_minimum_size = Vector2(50, 30)
		v.add_child(row)
	_layout(one, WR)
	# Lane edge-032: the row the bottom edge cuts shows as far as it goes (the list goes on) once 40 % of it does; less than
	# that looks like dirt and waits, as the one the top edge cuts does. The 4th row starts at 90 and the list is 95 high.
	t.check(_shown(v.get_child(2)) and not _shown(v.get_child(3)), "3 whole rows, and the 4th waits: 5 of its 30 px")
	for c: Array in [[6, false], [8, true]]:            # 11 of 30 px (37 %), 13 of 30 (43 %)
		one.scroll_vertical = c[0]
		_drawn(WR)
		t.check(one.scroll_vertical == c[0] and _shown(v.get_child(3)) == c[1], "scrolled to %d (%d): %d of the 4th row's 30 px at the bottom, it shows: %s" % [
			c[0], one.scroll_vertical, 5 + int(c[0]), _shown(v.get_child(3))])
		t.check(WR.ok(v), "scrolled to %d: no row is drawn that has to wait" % c[0])
	var second: Control = v.get_child(1)
	one.scroll_vertical = 45
	_drawn(WR)
	t.check(one.scroll_vertical == 45 and not _shown(second) and _shown(v.get_child(2)), "scrolled to 45 (%d): the cut 2nd row waits, the 3rd shows" % one.scroll_vertical)
	t.check(second.mouse_behavior_recursive == Control.MOUSE_BEHAVIOR_DISABLED, "a row that waits takes no click and shows no tooltip")
	one.scroll_vertical = 30
	_drawn(WR)
	t.check(one.scroll_vertical == 30, "the list scrolled to 30 (%d, bar %.0f of %.0f)" % [one.scroll_vertical, one.get_v_scroll_bar().page, one.get_v_scroll_bar().max_value])
	t.check(second.mouse_behavior_recursive == Control.MOUSE_BEHAVIOR_INHERITED, "shown again, it does")
	t.check(_shown(second) and not _shown(v.get_child(4)), "scrolled: the 2nd shows whole, the 5th waits (5 of its 30 px)")
	# one layout tells it many times (sort, resize, scroll): nothing is measured until the frame is drawn, then once
	one.scroll_vertical = 45
	for i in 5:
		v.sort_children.emit()
	t.check(_shown(second), "not measured before the frame is drawn")
	t.check(wr_waiting(WR) == 1, "one list waits, once (%d)" % wr_waiting(WR))
	_drawn(WR)
	t.check(wr_waiting(WR) == 0 and _shown(v.get_child(4)) and not _shown(second), "then it is")
	t.root.remove_child(one)
	one.free()
	GameTheme.ui_scale = keep

## Lane nits-2: a framed row whose words are all inside the list stays when only its frame's empty edge is cut ("Run by" on
## the levers page left a gap); once the top edge cuts the words it waits. The sixth, at the bottom, waits while less than 40 % of its
## 40 px shows: 6 and 9 px do not, 15 px (just under) neither, 17 px (just over) and 34 px do (edge-032).
func scene_test_g5_a_framed_row_stays_while_its_words_fit(t) -> void:
	const WR = preload("res://ui/whole_rows.gd")
	for deep in [false, true]:
		var sc := ScrollContainer.new()
		sc.size = Vector2(100, 200)
		t.root.add_child(sc)
		var v := VBoxContainer.new()
		v.add_theme_constant_override(&"separation", 0)
		sc.add_child(v)
		for i in 10:
			var row := PanelContainer.new()
			var sb := StyleBoxFlat.new()
			sb.set_content_margin_all(8)
			row.add_theme_stylebox_override(&"panel", sb)
			var words := Control.new()
			words.custom_minimum_size = Vector2(50, 24)
			row.add_child(words)
			v.add_child(row)                      # 40 px a row, the words from 8 to 32
		if deep:
			WR.watch_deep(v)
		else:
			WR.watch(v)
		_layout(sc, WR)
		for c: Array in [[0, true, true], [6, true, false], [9, false, false], [15, false, false], [17, false, true], [34, false, true]]:   # scrolled, first row shown, sixth shown
			sc.scroll_vertical = c[0]
			t.check(sc.scroll_vertical == c[0], "deep %s: the list scrolled to %d (%d)" % [deep, c[0], sc.scroll_vertical])
			_drawn(WR)
			t.check(_shown(v.get_child(0)) == c[1], "deep %s, scrolled %d: the first row shows: %s" % [deep, c[0], _shown(v.get_child(0))])
			t.check(_shown(v.get_child(5)) == c[2], "deep %s, scrolled %d: the sixth row shows: %s" % [deep, c[0], _shown(v.get_child(5))])
			t.check(WR.ok_deep(v) if deep else WR.ok(v), "deep %s, scrolled %d: no words cut" % [deep, c[0]])
		t.root.remove_child(sc)
		sc.free()

func wr_waiting(wr) -> int:
	return wr.get("_todo").size() if wr.get("_todo") != null else -1

func scene_test_g5_advice_is_never_cut(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	var help = load("res://tests/test_toast_screens.gd").new()
	var long := "Prices rose fast: food costs 12% more than a year ago and families have less left to spend on clothes and tools this season."
	var WR = load("res://ui/whole_rows.gd").new()
	for k: int in [2, 3]:
		var snap: Dictionary = Fake.make("boom")
		for it: Dictionary in snap.news.items:
			it["text"] = long
		var s = _screen(t, snap)
		_at_scale(s, k)
		var room := Vector2(608, 258) * k
		s.show_page("levers")
		var pg = s.pages["levers"]
		_layout(s.panel, WR)
		var most := 0
		for key: String in pg.lv:
			var d: Dictionary = pg.lv[key]
			if not d.st.is_visible_in_tree():
				continue
			d.st.nudge(1)
			_layout(s.panel, WR)
			for l: Label in [pg.fx_a, pg.fx_b, d.dl]:
				t.check(_wide(l) <= l.size.x + 0.5, "scale %d %s: '%s' is %d wide in %d" % [k, key, l.text, _wide(l), l.size.x])
			most = maxi(most, pg.fx_a.get_line_count() + pg.fx_b.get_line_count())
			var need: Vector2 = pg.get_combined_minimum_size()
			t.check(need.x <= room.x + 0.5 and need.y <= room.y + 0.5, "scale %d %s: the page needs %s, has %s" % [k, key, need, room])
		# the longest words the box can get: a rate with the bank on Auto that an official runs
		for w: Array in [[pg.fx_a, "Rate 5.25% -> 5.50%: loans dearer; businesses pay +$12,400 a year on $4.9M of loans."],
				[pg.fx_b, "The treasury pays +$12,400 a year on its debt. Borrowing and building react first; inflation follows in about 2 quarters. Auto is on: the bank may move it again at its next meeting.  Run by the treasurer: Apply overrules them (they stay on)."]]:
			(w[0] as Label).text = GameTheme.wrap_note(w[1], pg.get_script().get_script_constant_map().get("FX_W", 100000))
		_layout(s.panel, WR)
		var tall: Vector2 = pg.get_combined_minimum_size()
		t.check(tall.y <= room.y + 0.5, "scale %d: with the longest words the page needs %s, has %s" % [k, tall, room])
		print("SAY g5 scale %d: Expected at most %d lines, page %s of %s" % [k, most, tall, room])
		var page: Rect2 = pg.get_global_rect()
		var fx: Rect2 = pg.fx_b.get_global_rect()
		t.check(fx.end.y <= s.panel.get_global_rect().end.y, "scale %d: the Expected box %s stays in the window %s" % [k, fx, page])
		s.show_page("overview")
		_layout(s.panel, WR)
		var rows: Array = s.pages["overview"].news_rows
		var lines := 0
		for r: Dictionary in rows:
			var l: Label = r.text
			if not (r.row as Control).visible:
				continue
			t.check(_wide(l) <= l.size.x + 0.5, "scale %d: a Latest line of %d fits in %d" % [k, _wide(l), l.size.x])
			t.check(l.text.replace("\n", " ").ends_with("this season."), "scale %d: the story is whole: '%s'" % [k, l.text])
			t.check(l.clip_text == false and l.size.y >= l.get_combined_minimum_size().y - 0.5, "scale %d: all of its lines show" % k)
			lines += l.get_line_count()
		var needs: Vector2 = s.pages["overview"].get_combined_minimum_size()
		t.check(needs.x <= room.x + 0.5 and needs.y <= room.y + 0.5, "scale %d: Overview needs %s, has %s" % [k, needs, room])
		print("SAY g5 scale %d: Latest %d lines" % [k, lines])
		t.check(lines > 0 and lines <= 3, "scale %d: Latest keeps to 3 lines (%d)" % [k, lines])
		_drop(t, s)
	# the shelter line on the clock card
	GameTheme.ui_scale = keep
	var m = help._main_at(t, Vector2i(1280, 720))
	var hud = m.hud_survival
	var why := "12 at a fire with no room left, 7 on a work trip far from home, 3 waiting for a bed to be built"
	hud._shelter_raw = "Sheltered 10/32 (shelter places 10): " + why + ". build shelters or a campfire"
	if "_shelter_forms" in hud:
		hud._shelter_forms = hud.shelter_forms(10, 32, 10, why)
	hud._fit_card()
	var said: String = hud.shelter_label.text
	print("SAY g5 shelter: ", said.replace("\n", " / "))
	t.check(not said.contains("...") and said.count("\n") < hud.SHELTER_LINES and said.begins_with("Sheltered 10/32"), "the shelter line is whole: '%s'" % said)
	t.check(said.replace("\n", " ").contains("build shelters"), "and says what to do: '%s'" % said)
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The widest line of a label, px.
static func _wide(l: Label) -> float:
	var most := 0.0
	for line in l.text.split("\n"):
		most = maxf(most, l.get_theme_font(&"font").get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x)
	return most

# --- 6. Small ones -------------------------------------------------------------------------------------------------

func test_g6_names_words_and_chart(t) -> void:
	var Gov = load("res://ui/gov_screen.gd")
	var rows := [{"id": 63, "name": "Research hut"}, {"id": 7, "name": "Farm"}, {"id": 9, "name": "Farm"}]
	t.check(Gov.pub_name(rows, 63) == "Research hut" and Gov.pub_name(rows, 9) == "Farm #9", "a number only for two of a kind")
	var BC = load("res://ui/bldg_crew.gd")
	t.check(BC.staff_words("Learning 0 Novice\n6 meals/day") == "new to Learning\n6 meals/day", BC.staff_words("Learning 0 Novice\n6 meals/day"))
	t.check(BC.staff_words("Learning 10 Novice") == "Learning 10 Novice" and BC.staff_words("") == "", "others unchanged")
	t.check(EUI.citizens_note().contains("about 5 per person"), EUI.citizens_note())
	var ch = load("res://ui/econ/econ_chart.gd").new()
	ch.set_data([[50000, 80000, 97000]], [Color.RED], {"zero": true})
	t.check(ch._lo_v == 0, "a treasury never below 0 has a scale from 0, not %d" % ch._lo_v)
	ch.set_data([[-500, 800]], [Color.RED], {"zero": true})
	t.check(ch._lo_v < -500, "one that was still shows it (%d)" % ch._lo_v)
	ch.free()
