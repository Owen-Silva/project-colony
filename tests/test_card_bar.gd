extends RefCounted
## Lane v034-join: no building's card lies over the hotbar and the pack box on a big window. small-9 gave the reason a
## line of its own above the details; with few details left to scroll the smelter's card then lay over the "Pack" bar.
## Every kind of building, in five states, in a new world and in a town with citizens.
## Twice at the big sizes: with the minimap up, as after N (the least room a card can have), and with it hidden, which is
## how the game opens a card.
## COLONY_CARD_BAR=all: small windows too, and one line per card, to compare two trees. 568x320 is a low window, where the cards may lie over the bar: never judged.
## KNOWN: cards that lay over the bar in v0.3.3 too. Each has all five red lines at once (no way in, worn, on fire): title,
## red lines and buttons alone are taller than the room over the bar, so nothing is left that could scroll. Any other
## kind or state over the bar is red.
## The ground is a fixed one: a new game's is random, and "no way in" and "status" say other things on other ground.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Levels = preload("res://sim/levels.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const HUD = preload("res://tests/test_uifix_hud.gd")
const Panels = preload("res://tests/test_panel1222.gd")
const CW = preload("res://tests/test_crew_wage.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
const LOW := Vector2i(568, 320)
const KNOWN := ["saltpeter_works", "airport", "coal_generator", "dock", "harbour", "house", "mine", "oil_pump", "shelter",
	"stone_house", "storage", "warehouse"]
const KNOWN_320 := ["town_hall"]
# of 230 cards, how many may scroll their middle part (cards where only the details scroll are printed, not judged)
const SCROLL_MAX := {"new": 125, "town": 183}         # minimap up. v0.3.3 had 85 in the town, but laid 147 cards over the bar
const SCROLL_HIDDEN := {"new": 0, "town": 3}          # minimap hidden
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
	var s = CW._town(43, true) if town else null
	if town:
		s.colony.tech.levels_switch_on()
		s.colony.tech.unlock_all(true)
	var views: Array = []
	for vp: Vector2i in SIZES + (SMALL if all else []):
		views.append([vp, true])
	for vp: Vector2i in SIZES:
		views.append([vp, false])
	for view: Array in views:
		var vp: Vector2i = view[0]
		var map: bool = view[1]
		var name := "%dx%d%s %s" % [vp.x, vp.y, "" if map else "-nomap", "town" if town else "new"]
		var m = hud._main_at(t, vp)
		if not town:
			s = Sim.new()
			s.new_game(43)
		m._attach(s)
		if m.landing_laws != null and m.landing_laws.is_open():
			m.landing_laws.close()
		hud._rich(m)
		if m.minimap != null and not map:
			m.minimap.visible = false
		var n := 0
		var lay := 0
		var scroll := 0
		var details := 0           # only the details scroll
		var titles := {}           # kinds whose title takes two lines
		var wide := {}
		var over: Array = []
		var bad: Array = []
		for kind: String in Panels._kinds():
			for case: String in CASES:
				var r: Dictionary = _card(hud, m, kind, case)
				if r.is_empty():
					continue
				n += 1
				if r.scroll:
					scroll += 1
				elif r.details:
					details += 1
				if r.lines > 1:
					titles[kind] = true
				if r.need > wide.get(kind, [0.0])[0]:
					wide[kind] = [r.need, r.row]
				var known: bool = case == CASES[4] and (kind in KNOWN or vp.x == 320 and kind in KNOWN_320)
				if r.over:
					lay += 1
				if r.over and not known:
					over.append("%s (%s) %s" % [kind, case, r.box])
				if r.bad != "":
					bad.append("%s (%s): %s" % [kind, case, r.bad])
				if all:
					print("CARD %s %s (%s) %s%s%s" % [name, kind, case, r.box, " OVER" if r.over else "", r.parts])
		print("  card_bar %s: %d cards, %d over the bar %s (%d not known), %d scroll, %d more only their details, %d titles on two lines %s" % [name, n, lay, m.hud_colony._hotbar_rect(), over.size(), scroll, details, titles.size(), titles.keys()])
		if all:
			for kind: String in wide:
				print("WIDE %s %s %.1f %s" % [name, kind, wide[kind][0], wide[kind][1]])
		if vp in SIZES:
			var most: int = (SCROLL_MAX if map else SCROLL_HIDDEN)["town" if town else "new"]
			t.check(n > 200, "%s: only %d cards seen" % [name, n])
			t.check(over.is_empty() and (map or lay == 0), "%s: %d of %d cards over the hotbar / pack box %s: %s" % [name, over.size() if map else lay, n, m.hud_colony._hotbar_rect(), over.slice(0, 8)])
			t.check(scroll <= most, "%s: %d of %d cards must be scrolled, at most %d" % [name, scroll, n, most])
			t.check(bad.is_empty(), "%s: %d of %d cards not whole: %s" % [name, bad.size(), n, bad.slice(0, 6)])
		elif vp in SMALL and vp != LOW:
			t.check(over.is_empty(), "%s: %d of %d cards over the hotbar / pack box: %s" % [vp, over.size(), n, over.slice(0, 8)])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## What makes the card as wide as it must be: the widest row, by its first words.
func _widest(n: Control) -> String:
	var at := n
	while at is Container and not at is HBoxContainer:
		var best: Control = null
		for ch in at.get_children():
			if ch is Control and ch.visible and not ch is ScrollBar \
					and (best == null or ch.get_combined_minimum_size().x > best.get_combined_minimum_size().x):
				best = ch
		if best == null:
			break
		at = best
	var words := PackedStringArray()
	for l in [at] + at.find_children("*", "", true, false):
		if (l is Label or l is Button) and l.visible and l.text != "":
			words.append(String(l.text).left(28))
	return "%s [%s]" % [at.name, ", ".join(words.slice(0, 6))]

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
		out = {"box": box, "over": box.intersects(hc._hotbar_rect()), "bad": say, "need": hc.panel.get_combined_minimum_size().x / k,
			"row": _widest(hc.panel), "scroll": hc._mid_box.size.y < hc._mid.size.y - 1.0,
			"details": hc._info_box.size.y < hc._info.size.y - 1.0, "lines": hc._title.get_line_count(), "parts": " mid %d of %d, details %d of %d, hint %d, red %d" % [hc._mid_box.size.y,
			hc._mid.size.y, hc._info_box.size.y, hc._info.size.y, hc._hint.size.y if hc._hint.visible else 0.0,
			hc._alert.size.y if hc._alert.visible else 0.0]}
	m.deselect()
	for x: Dictionary in put:
		c.buildings.erase(x)
		c._by_id.erase(int(x.id))
	for p: Vector2i in was:
		w.set_tile(p.x, p.y, was[p])
	return out
