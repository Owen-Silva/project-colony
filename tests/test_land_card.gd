extends RefCounted
## Lane land-card: (1) the Landing laws card docks beside the landed camp and main moves the view so the crate and
## the party sit in the screen part the card leaves free; the view glides back after the card closes. (2) The HUD's
## citizens row names what each number counts: at landing it read "Families 0" (the families' own stores, 0 because
## the landing supplies are all public) although 6 families exist.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const LandingLaws = preload("res://ui/landing_laws.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const GameTheme = preload("res://ui/game_theme.gd")

func _cit_sim(seed: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	return s

func test_hud_cit_row_names_its_numbers(t) -> void:
	var s = _cit_sim(4242)
	var before := ColonyHud.cit_text(s)
	t.check(UiApi.family_ids(s).size() == 0 and before.begins_with("No families") and not before.contains("Approval"),
		"before the landing tick: no families, no made-up approval: '%s'" % before)
	t.check(ColonyHud.cit_text(s, true).begins_with("No families  Public "), "compact, no families: '%s'" % ColonyHud.cit_text(s, true))
	s.step()
	var n: int = UiApi.family_ids(s).size()
	var pub := 0
	var fam := 0
	for row in UiApi.stock_rows(s):
		pub += int(row[1])
		fam += int(row[2])
	var txt := ColonyHud.cit_text(s)
	t.check(n > 0 and txt.begins_with("%d families" % n), "landed: the row counts the real families (%d): '%s'" % [n, txt])
	t.check(txt.contains("Public stores %d" % pub) and txt.contains("Family stores %d" % fam) and pub > 0,
		"landed: the stores say whose they are (public %d, families %d): '%s'" % [pub, fam, txt])
	t.check(not txt.contains("Families 0"), "no bare 'Families 0' while families exist: '%s'" % txt)
	t.check(txt.ends_with("Approval %d" % UiApi.approval(s)), "approval shown once families exist: '%s'" % txt)
	# the short form a narrow window gets (640x360: the full row would run under the minimap): same numbers, each named,
	# and never longer than row 2 (the status line), so it does not widen the bar
	var short := ColonyHud.cit_text(s, true)
	t.check(short == "%d fam.  Public %d  Family %d  Appr. %d" % [n, pub, fam, UiApi.approval(s)],
		"compact: every number named: '%s'" % short)
	var row2 := ColonyHud.status_text(s.colony)
	t.check(short.length() <= row2.length() and short.length() < txt.length(),
		"compact row (%d chars) no longer than the status row (%d), shorter than the full one (%d)" % [short.length(), row2.length(), txt.length()])
	Sim.citizens_new_worlds = false
	var off = Sim.new()
	off.new_game(4242)
	t.check(ColonyHud.cit_text(off) == "", "citizens off: no row")

## The dock rule at other window sizes (art px x the current ui scale): wide = right, too narrow = bottom, tiny = centre.
func scene_test_land_card_dock_rule(t) -> void:
	var c := LandingLaws.new()
	t.root.add_child(c)
	var k := float(GameTheme.ui_scale)
	var ps: Vector2 = c.panel.get_combined_minimum_size()
	for case in [[Vector2(640, 360), LandingLaws.Dock.RIGHT], [Vector2(960, 540), LandingLaws.Dock.RIGHT],
			[Vector2(ps.x / k + 40, 384), LandingLaws.Dock.BOTTOM], [Vector2(ps.x / k, ps.y / k + 20), LandingLaws.Dock.CENTER]]:
		var vp: Vector2 = case[0] * k
		c.layout_for(vp)
		var pr := Rect2(c.panel.position, c.panel.size)
		t.check(c.dock == case[1], "%s: dock %d (want %d)" % [case[0], c.dock, case[1]])
		if c.dock != LandingLaws.Dock.CENTER:
			t.check(Rect2(Vector2.ZERO, vp).encloses(pr) and not c.free_rect.intersects(pr) and c.free_rect.has_area(),
				"%s: card inside the window, free area clear of it (card %s, free %s)" % [case[0], pr, c.free_rect])
		else:
			t.check(not c.free_rect.has_area(), "%s: centred, no free area" % case[0])
	c.queue_free()

## A new citizens world at the test window: the crate and every landed colonist are on screen and clear of the card;
## after a pick the view glides back to the hero (shift 0) and the card's numbers hold.
func scene_test_land_card_camp_beside_card(t) -> void:
	# Headless runs a 64x64 window, so the game runs in its own fresh 1280x720 SubViewport. Resizing the shared root
	# window instead would fire the size_changed lambdas MenuBar.fit_above leaves behind for menus earlier tests freed.
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "land_card_saves/"
	m.worlds_dir = t.tmp_dir + "land_card_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var meta: Dictionary = m.world_store.create_world("Land card", 4242, Defs.Difficulty.CHILL, "")
	Sim.citizens_new_worlds = true
	m.prefs.citizens = true
	m._on_new_world(String(meta.id))
	Sim.citizens_new_worlds = false
	var card = m.landing_laws
	t.check(card.is_open() and m.sim.colony.cit_host.landed, "the card is open over a landed camp")
	for i in 3:
		m._process(0.05)
	var vp: Rect2 = m.get_viewport().get_visible_rect()
	var pr: Rect2 = card.panel.get_global_rect()
	t.check(card.dock == LandingLaws.Dock.RIGHT and vp.encloses(pr), "docked right at %s (card %s)" % [vp.size, pr])
	var home: Vector2 = m.tile_to_screen(m.sim.colony.home)
	t.check(card.free_rect.has_point(home) and not pr.has_point(home) and
		home.distance_to(card.free_rect.get_center()) <= Defs.TILE_PX * m.zoom,
		"the crate sits in the middle of the free area (%s, free %s)" % [home, card.free_rect])
	var clear := 0
	for a in m.sim.colony.agents:
		var p: Vector2 = m.tile_to_screen(Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB))
		if vp.has_point(p) and not pr.has_point(p):
			clear += 1
	t.check(clear == m.sim.colony.agents.size(), "every colonist clear of the card: %d/%d" % [clear, m.sim.colony.agents.size()])
	var hud_txt: String = ColonyHud.cit_text(m.sim)
	t.check(hud_txt.begins_with("%d families" % UiApi.family_ids(m.sim).size()), "HUD at landing: '%s'" % hud_txt)
	card.close()
	var was: Vector2 = card._shift
	m._process(0.05)
	t.check(card._shift.length() < was.length() and card._shift.length() > 0.0, "the view glides back, no jump (%s -> %s)" % [was, card._shift])
	for i in 40:
		m._process(0.05)
	t.check(card._shift == Vector2.ZERO, "back on the hero after the glide (%s)" % card._shift)
	sv.queue_free()
