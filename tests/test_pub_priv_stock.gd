extends RefCounted
## Lane pub-priv-stock: the Overview's Stock card and the Trade screen's Have column under citizens. The depot holds
## public goods and families' goods and the government (Take, traders) only gets the public share. Citizens on: the
## Overview's count is the public share, a crest Family cell after it shows the families' share (blank at 0) and a
## Public / Family key sits under the Stock head; the Trade screen's Have is the public share in brass, its tooltip
## names the families' share. Citizens off: both screens as before (no extra nodes, counts = the stock).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Overview = preload("res://ui/overview.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const SEED := 4242
const R = Defs.Res

static func _sim(on: bool):
	Sim.citizens_new_worlds = on
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	return s

## Nodes under n, skipping `skip`'s subtree (the Overview's Buildings grid is rebuilt on every refresh, as before).
static func _count(n: Node, skip: Node = null) -> int:
	if n == skip:
		return 0
	var k := 1
	for ch in n.get_children():
		k += _count(ch, skip)
	return k

## 12 logs (2 public), 5 stone (all families'), 7 food (all public).
static func _split(s) -> void:
	var cit = s.colony.cit
	s.colony.stock[R.LOGS] = 12
	cit.pub[R.LOGS] = 2
	s.colony.stock[R.STONE] = 5
	cit.pub[R.STONE] = 0
	s.colony.stock[R.FOOD] = 7
	cit.pub[R.FOOD] = 7

func test_pub_priv_stock_glyphs(t) -> void:
	for line: String in TradeScreen.HAVE_PUBLIC_TIP.split("\n"):
		for ch in line:
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, line])
	for line: String in ["Families hold 10 more: theirs, traders never get them.", "you have 2 public.",
			"while the depot holds less than 5, families' goods too (0 short now)."]:
		for ch in line:
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, line])

func scene_test_pub_priv_overview_off_unchanged(t) -> void:
	var s = _sim(false)
	t.check(s.colony.cit == null, "off: no citizens")
	s.colony.stock[R.LOGS] = 12
	var ov = Overview.new()
	var n0 := _count(ov, ov._bld_grid)
	ov.refresh(s)
	var n1 := _count(ov, ov._bld_grid)
	t.check(n1 == n0, "off: refresh adds no nodes outside the Buildings grid (%d -> %d)" % [n0, n1])
	t.check(ov.cit_key == null and ov.fam_cells.is_empty(), "off: no key or family cells made")
	t.check(ov.find_child("CitKey", true, false) == null, "off: no CitKey node")
	t.check((ov._stock[R.LOGS] as Label).text == "12", "off: the count is the stock: %s" % (ov._stock[R.LOGS] as Label).text)
	t.check((ov._stock[R.LOGS] as Label).get_parent().get_child_count() == 3, "off: a stock row is icon, name, count")
	ov.free()

func scene_test_pub_priv_overview_on_split(t) -> void:
	var s = _sim(true)
	t.check(s.colony.cit != null, "on: citizens in the new world")
	_split(s)
	var ov = Overview.new()
	ov.refresh(s)
	t.check(ov.cit_key != null and ov.cit_key.visible, "on: the Public / Family key shows")
	t.check(ov.cit_key.get_index() == 1 and ov.cit_key.get_parent() == ov._stock_box, "on: the key sits under the Stock head")
	t.check(ov.fam_cells.size() == Defs.RES_COUNT, "on: a family cell per good")
	for r in Defs.RES_COUNT:
		var fc: Control = ov.fam_cells[r]
		t.check(fc.get_parent() == (ov._stock[r] as Label).get_parent() and fc.get_index() == (ov._stock[r] as Label).get_index() + 1,
			"on: %s's family cell follows its count" % Defs.RES_IDS[r])
	var cnt := func(r: int) -> String: return (ov._stock[r] as Label).text
	var fam := func(r: int) -> Control: return ov.fam_cells[r]
	var word := func(r: int) -> Label: return (ov.fam_cells[r] as Control).get_node("Word")
	t.check(cnt.call(R.LOGS) == "2", "on: logs count = public 2: %s" % cnt.call(R.LOGS))
	t.check(word.call(R.LOGS).text == "10" and fam.call(R.LOGS).modulate.a == 1.0, "on: logs family cell shows 10")
	t.check(word.call(R.LOGS).get_theme_color("font_color") == OwnMarks.FAMILY_TEXT, "on: the family count in the crest red")
	t.check(cnt.call(R.STONE) == "0" and word.call(R.STONE).text == "5", "on: stone 0 public, family 5")
	t.check((ov._stock[R.STONE] as Label).get_parent().visible, "on: a row with only families' goods still shows")
	t.check(cnt.call(R.FOOD) == "7" and fam.call(R.FOOD).modulate.a == 0.0, "on: food all public, family blank")
	t.check(String(fam.call(R.LOGS).tooltip_text) == StorageScreen.FAMILY_TIP, "on: family cell tooltip")
	t.check(ov.values["Stored"].text.begins_with(str(int(s.colony.stock_total()))), "on: Stored stays the depot total: %s" % ov.values["Stored"].text)
	t.check(ov.values["Food"].text == "7", "on: Food stays the total: %s" % ov.values["Food"].text)
	# another world without citizens: back to the plain card
	var off = _sim(false)
	off.colony.stock[R.LOGS] = 12
	ov.refresh(off)
	t.check(not ov.cit_key.visible, "off again: key hidden")
	var shown := 0
	for c in ov.fam_cells:
		shown += 1 if (c as Control).visible else 0
	t.check(shown == 0, "off again: %d family cells shown" % shown)
	t.check(cnt.call(R.LOGS) == "12", "off again: the count is the stock")
	ov.free()

func _trade(t, s):
	var scr = TradeScreen.new()
	scr.sim = s
	t.root.add_child(scr)
	return scr

func _drop(t, scr) -> void:
	t.root.remove_child(scr)
	scr.queue_free()

func scene_test_pub_priv_trade_off_unchanged(t) -> void:
	var s = _sim(false)
	s.colony.stock[R.LOGS] = 12
	s.trade.keep[R.LOGS] = 0
	s.trade.sell[R.LOGS] = true
	var scr = _trade(t, s)
	var n0 := _count(scr)
	scr.refresh(s)
	t.check(_count(scr) == n0, "off: refresh adds no nodes (%d -> %d)" % [n0, _count(scr)])
	var hl: Label = scr.levers[R.LOGS].have
	t.check(hl.text == "12", "off: Have is the stock: %s" % hl.text)
	t.check(not hl.has_theme_color_override(&"font_color"), "off: Have keeps the theme colour")
	var tip := String((scr.levers[R.LOGS].row as Control).tooltip_text)
	t.check(tip.begins_with("Logs: you have 12. Keep at least 0.") and not tip.contains("amilies") and tip.contains("(12 now)"),
		"off: the row tooltip as before: %s" % tip)
	for hd in scr._have_heads:
		t.check(String((hd as Label).tooltip_text) == "" and (hd as Label).mouse_filter == Control.MOUSE_FILTER_IGNORE, "off: Have head untouched")
	_drop(t, scr)

func scene_test_pub_priv_trade_on_public_have(t) -> void:
	var s = _sim(true)
	t.check(s.colony.cit != null, "on: citizens in the new world")
	_split(s)
	s.trade.keep[R.LOGS] = 0
	s.trade.sell[R.LOGS] = true
	var scr = _trade(t, s)
	scr.refresh(s)
	var hl: Label = scr.levers[R.LOGS].have
	t.check(hl.text == "2", "on: Have = public 2: %s" % hl.text)
	t.check(hl.get_theme_color("font_color") == OwnMarks.PUBLIC_TEXT, "on: Have in the brass Public colour")
	t.check((scr.levers[R.STONE].have as Label).text == "0", "on: stone Have 0 (all families')")
	var tip := String((scr.levers[R.LOGS].row as Control).tooltip_text)
	t.check(tip.contains("you have 2 public") and tip.contains("Families hold 10 more") and tip.contains("(2 now)"),
		"on: the row tooltip names the public 2, the families' 10, sells at most 2: %s" % tip)
	var ftip := String((scr.levers[R.FOOD].row as Control).tooltip_text)
	t.check(not ftip.contains("Families hold"), "on: no family line when all is public: %s" % ftip)
	t.check(scr._have_heads.size() == 2, "two Have heads")
	for hd in scr._have_heads:
		t.check(String((hd as Label).tooltip_text) == TradeScreen.HAVE_PUBLIC_TIP, "on: Have head tooltip")
	# families' goods change alone: the tooltip follows
	s.colony.stock[R.LOGS] = 20
	scr.refresh(s)
	tip = String((scr.levers[R.LOGS].row as Control).tooltip_text)
	t.check(hl.text == "2" and tip.contains("Families hold 18 more"), "on: families' share moves the tooltip: %s" % tip)
	# another world without citizens: back to the plain column
	var off = _sim(false)
	off.colony.stock[R.LOGS] = 12
	scr.refresh(off)
	t.check(hl.text == "12" and not hl.has_theme_color_override(&"font_color"), "off again: Have = stock, theme colour")
	for hd in scr._have_heads:
		t.check(String((hd as Label).tooltip_text) == "", "off again: Have head tooltip gone")
	_drop(t, scr)
