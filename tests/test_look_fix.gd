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
