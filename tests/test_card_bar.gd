extends RefCounted
## Lane v034-join: no building's card lies over the hotbar and the pack box on a big window. small-9 gave the reason a
## line of its own above the details; with few details left to scroll the smelter's card then lay over the "Pack" bar.
## Every kind of building, in five states, in a new world and in a town with citizens.
## COLONY_CARD_BAR=all: small windows too (counted, not judged), and one line per card, to compare two trees.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const HUD = preload("res://tests/test_uifix_hud.gd")
const Panels = preload("res://tests/test_panel1222.gd")
const CW = preload("res://tests/test_crew_wage.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
const SMALL := [Vector2i(844, 390), Vector2i(393, 852), Vector2i(320, 568), Vector2i(568, 320)]
const CASES := ["nobody", "at work", "at its target", "no power, worn, fire", "no way in, worn, fire"]

func scene_test_card_bar_new_world(t) -> void:
	_walk(t, false)

func scene_test_card_bar_town_with_citizens(t) -> void:
	_walk(t, true)

func _walk(t, town: bool) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	var all := OS.get_environment("COLONY_CARD_BAR") == "all"
	var s = null
	if town:
		s = CW._town(43, true)
		s.colony.tech.levels_switch_on()
		s.colony.tech.unlock_all(true)
	for vp: Vector2i in SIZES + (SMALL if all else []):
		var m = hud._main_at(t, vp)
		if town:
			m._attach(s)
			if m.landing_laws != null and m.landing_laws.is_open():
				m.landing_laws.close()
		hud._rich(m)
		var n := 0
		var over: Array = []
		var bad: Array = []
		for kind: String in Panels._kinds():
			for case: String in CASES:
				var r: Dictionary = _card(hud, m, kind, case)
				if r.is_empty():
					continue
				n += 1
				if r.over:
					over.append("%s (%s) %s" % [kind, case, r.box])
				if r.bad != "":
					bad.append("%s (%s): %s" % [kind, case, r.bad])
				if all:
					print("CARD %dx%d %s %s (%s) %s%s%s" % [vp.x, vp.y, "town" if town else "new", kind, case, r.box, " OVER" if r.over else "", r.parts])
		print("  card_bar %dx%d %s: %d cards, %d over the bar %s" % [vp.x, vp.y, "town" if town else "new", n, over.size(), m.hud_colony._hotbar_rect()])
		if vp in SIZES:
			t.check(n > 200, "%s: only %d cards seen" % [vp, n])
			t.check(over.is_empty(), "%s: %d of %d cards over the hotbar / pack box %s: %s" % [vp, over.size(), n, m.hud_colony._hotbar_rect(), over.slice(0, 8)])
			t.check(bad.is_empty(), "%s: %d of %d cards not whole: %s" % [vp, bad.size(), n, bad.slice(0, 6)])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## One card: where it lies, whether it lies over the bar, and what is wrong with it.
func _card(hud, m, kind: String, case: String) -> Dictionary:
	var c = m.sim.colony
	var w = c.world
	var hc = m.hud_colony
	var h: Vector2i = m.sim.hero_tile()
	var at := Vector2i(posmod(h.x + 20, Defs.WORLD_W), h.y + 40)
	var put: Array = []
	var was: Dictionary = {}
	var b: Dictionary = c._new_building(kind, at.x, at.y)
	put.append(b)
	if case == "at work" or case == "at its target":       # with power, if it needs any
		var gen: Dictionary = c._new_building("coal_generator", posmod(at.x - 5, Defs.WORLD_W), at.y)
		gen["fuel"] = 1000
		gen.workers = Levels.crew_max(gen)
		put.append(gen)
		put.append(c._new_building("power_pole", posmod(at.x - 1, Defs.WORLD_W), at.y))
	for x: Dictionary in put:
		x.done = true
		c._add_building(x)
	if case != "nobody":
		b.workers = Levels.crew_max(b)
	if case == "at its target":
		b["target"] = 5
	if case.ends_with("fire"):
		b["wear"] = 90
		b["fire"] = 12
	if case.begins_with("no way in"):                       # water all round it: the red line, not "shut in"
		for y in range(at.y - 1, at.y + int(b.h) + 1):
			for x in range(at.x - 1, at.x + int(b.w) + 1):
				if not Rect2i(at.x, at.y, int(b.w), int(b.h)).has_point(Vector2i(x, y)):
					was[Vector2i(x, y)] = w.tile(x, y)
					w.set_tile(x, y, Defs.Terrain.WATER)
		b["unreach"] = c.tick + 100000
	c.power.refresh(c)
	m.select_building(int(b.id))
	for i in 2:
		hc.show_building(m.sim, int(b.id))
		hud._settle(m)
	var out := {}
	if hc.panel.is_visible_in_tree():
		var k: int = GameTheme.scale_for(m.get_viewport().get_visible_rect().size)
		var box: Rect2 = hc.panel.get_global_rect()
		var say := ""
		if not Rect2(Vector2.ZERO, m.get_viewport().get_visible_rect().size).grow(1).encloses(box):
			say = "off the screen %s" % box
		for l in [hc._title, hc.get("_why"), hc._alert, hc._hint]:
			if l != null and l.is_visible_in_tree() and not box.grow(1).encloses(l.get_global_rect()):
				say = "'%s' %s outside the card %s" % [String(l.text).left(30), l.get_global_rect(), box]
		hc.show_building(m.sim, int(b.id))
		hud._settle(m)
		if hc.panel.get_global_rect() != box:
			say = "does not stand still: %s, then %s" % [box, hc.panel.get_global_rect()]
		if GameTheme.ui_scale != k:
			say = "judged at scale %d, not %d" % [GameTheme.ui_scale, k]
		elif hc._mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED and hc._mid_box.size.y < 24 * k - 0.5:
			say = "only %d px of its middle part show" % hc._mid_box.size.y        # two lines and a half
		out = {"box": box, "over": box.intersects(hc._hotbar_rect()), "bad": say, "parts": " mid %d of %d, details %d of %d, hint %d, red %d" % [hc._mid_box.size.y,
			hc._mid.size.y, hc._info_box.size.y, hc._info.size.y, hc._hint.size.y if hc._hint.visible else 0.0,
			hc._alert.size.y if hc._alert.visible else 0.0]}
	m.deselect()
	for x: Dictionary in put:
		c.buildings.erase(x)
		c._by_id.erase(int(x.id))
	for p: Vector2i in was:
		w.set_tile(p.x, p.y, was[p])
	return out
