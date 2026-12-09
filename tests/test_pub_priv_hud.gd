extends RefCounted
## Lane pub-priv-hud: the top resource bar under citizens. The depot holds public goods and families' goods and the
## government only gets the public share, so with citizens on each count is the public share in brass
## (OwnMarks.PUBLIC_TEXT_DARK) and the chip's tooltip names the families' share. Citizens off: the bar as before
## (no extra nodes, counts = the stock, no colour override, tooltip = the good's name).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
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

static func _count(n: Node) -> int:
	var k := 1
	for ch in n.get_children():
		k += _count(ch)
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

static func _name(r: int) -> String:
	return String(Defs.RES_NAMES[r]).capitalize()

func test_pub_priv_hud_glyphs(t) -> void:
	for line: String in ["Logs: 2 public, yours to take", "Families hold 10 more: theirs, the government can't use them."]:
		for ch in line:
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, line])

func scene_test_pub_priv_hud_off_unchanged(t) -> void:
	var s = _sim(false)
	t.check(s.colony.cit == null, "off: no citizens")
	s.colony.stock[R.LOGS] = 12
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	var bar: Control = hud._res_bar
	var n0 := _count(bar)
	hud.refresh(s, 0)
	var n1 := _count(bar)
	t.check(n1 == n0, "off: refresh adds no nodes to the resource bar (%d -> %d)" % [n0, n1])
	t.check((hud._res_counts[R.LOGS] as Label).text == "12", "off: the count is the stock: %s" % (hud._res_counts[R.LOGS] as Label).text)
	for r in Defs.RES_COUNT:
		t.check(not (hud._res_counts[r] as Label).has_theme_color_override("font_color"), "off: %s count has no colour override" % _name(r))
		t.check((hud._res_chips[r] as Control).tooltip_text == _name(r), "off: %s tooltip is the name: '%s'" % [_name(r),
			(hud._res_chips[r] as Control).tooltip_text])
		t.check((hud._res_chips[r] as Control).get_child_count() == 2, "off: %s chip is icon + count" % _name(r))
	t.check(not hud.cit_label.visible, "off: no citizens line")
	hud.free()

func scene_test_pub_priv_hud_on_public_share(t) -> void:
	var s = _sim(true)
	t.check(s.colony.cit != null, "on: citizens in the new world")
	_split(s)
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	var bar: Control = hud._res_bar
	var n0 := _count(bar)
	hud.refresh(s, 0)
	t.check(_count(bar) == n0, "on: still no new nodes in the bar (%d -> %d)" % [n0, _count(bar)])
	var logs: Label = hud._res_counts[R.LOGS]
	t.check(logs.text == "2", "on: logs count is the public 2: %s" % logs.text)
	t.check(logs.has_theme_color_override("font_color") and logs.get_theme_color("font_color") == OwnMarks.PUBLIC_TEXT_DARK,
		"on: the count is public brass")
	var lt: String = (hud._res_chips[R.LOGS] as Control).tooltip_text
	t.check(lt == "Logs: 2 public, yours to take\nFamilies hold 10 more: theirs, the government can't use them.",
		"on: logs tooltip names both shares: '%s'" % lt)
	t.check((hud._res_counts[R.STONE] as Label).text == "0", "on: stone (all families') shows 0 public")
	t.check(is_equal_approx((hud._res_chips[R.STONE] as Control).modulate.a, 0.5), "on: no public stone = dimmed")
	t.check((hud._res_chips[R.STONE] as Control).tooltip_text.contains("Families hold 5 more"), "on: stone tooltip names 5 families'")
	t.check((hud._res_counts[R.FOOD] as Label).text == "7", "on: all-public food shows 7")
	var ft: String = (hud._res_chips[R.FOOD] as Control).tooltip_text
	t.check(ft == "Food: 7 public, yours to take", "on: food tooltip has no families line: '%s'" % ft)
	# Back to a world without citizens (a new game): the bar is plain again.
	var off = _sim(false)
	off.colony.stock[R.LOGS] = 12
	hud.refresh(off, 0)
	t.check(logs.text == "12" and not logs.has_theme_color_override("font_color"), "off again: plain count, no brass")
	t.check((hud._res_chips[R.LOGS] as Control).tooltip_text == "Logs", "off again: tooltip is the name")
	hud.free()
