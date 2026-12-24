extends RefCounted
## Lane qa-rows (play test 2026-12-23, research qa-1223-play.md): small screen faults, each with its own check.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Help = preload("res://tests/test_play_fix.gd")
const Hooks = preload("res://tests/test_army_colony_hooks.gd")
const TCD = preload("res://tests/test_civ_desk.gd")
const TC = preload("res://tests/test_civ_diplo.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TCL = preload("res://tests/test_civ_landing.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Landing = preload("res://sim/civs/civ_landing.gd")
const ArmyBanner = preload("res://ui/army_banner.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const Levels = preload("res://sim/levels.gd")
const Tech = preload("res://sim/tech.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")

# --- row 19: "Sheltered 81/86" with 5 soldiers, while the Sleep card says everyone is sheltered ---

func scene_test_r19_sheltered_counts_who_needs_a_bed(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = Help.new()._main_at(t, Vector2i(1280, 720))
	var c = m.sim.colony
	var people: int = c.agents.size()
	c.mil = Hooks._mil(5)
	t.check(people > 0 and c.population() == people + 5, "%d colonists and 5 soldiers: %d people" % [people, c.population()])
	m.sim.day_time = Defs.NIGHT_START + 10
	c.night_call = true
	for a in c.agents:
		a.inside = true
	var hud = m.hud_survival
	hud.refresh(m.sim)
	var said: String = hud._shelter_raw
	print("SAY r19 all in: ", said)
	t.check(said.begins_with("Sheltered %d/%d" % [c.sheltered_count(), people]), "the clock card counts who needs a bed: '%s'" % said)
	t.check(c.sheltered_count() == people and not hud._shelter_red, "all in: not red (%d of %d)" % [c.sheltered_count(), people])
	# one still out: both cards must say so
	c.agents[0].inside = false
	hud.refresh(m.sim)
	print("SAY r19 one out: ", hud._shelter_raw)
	t.check(String(hud._shelter_raw).begins_with("Sheltered %d/%d" % [people - 1, people]), "one out: '%s'" % hud._shelter_raw)
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- row 24: "You share" was cut to "You shar" in the agreement form ---

func scene_test_r24_every_choice_of_a_term_shows_whole(t) -> void:
	var s = TC._world()
	var c = TCD._solo(t, s)
	var cid: int = TC._easy(s)
	TCD._calm(s, c, cid)
	TCD._show(t, c, cid)
	TCD._press(t, c, "OfferAgreement")
	var f = c.desk.civs.form
	var seen := 0
	for k in Diplo.KINDS.size():
		var q: Dictionary = f._fresh(k, 0)
		if q.is_empty():
			continue
		f.terms = [q]
		f._build()
		c.tick()
		var row = c.find("Row_0")
		for nm in ["Kind", "Side", "Often"]:
			var o = row.find_child(nm, true, false) as OptionButton
			if o == null:
				continue
			var room := o.size.x
			o.clip_text = false          # what it needs to show its words whole
			var keep: int = o.selected
			for i in o.item_count:
				o.select(i)
				seen += 1
				t.check(o.get_minimum_size().x <= room, "%s, %s: '%s' needs %d px and has %d" % [Diplo.KINDS[k], nm, o.text, o.get_minimum_size().x, room])
			o.select(keep)
			o.clip_text = true
		t.check(row.get_combined_minimum_size().x <= f.scroll.size.x, "%s: the row fits its list (%d of %d)" % [Diplo.KINDS[k], row.get_combined_minimum_size().x, f.scroll.size.x])
	t.check(seen > 20, "%d choices looked at" % seen)
	c.host.queue_free()

# --- row 20: one letter card said "10 min ago", "It runs for 5 days" and "13 game hours" ---

func test_r20_letters_use_the_game_clock(t) -> void:
	var hour: int = Defs.DAY_TICKS / 24
	for w in [[0, "just now"], [hour - 1, "just now"], [hour, "1 game hour ago"], [hour * 5 + 3, "5 game hours ago"],
			[hour * 24 - 1, "23 game hours ago"], [hour * 24, "1 day ago"], [hour * 47, "1 day ago"], [hour * 24 * 12 + 9, "12 days ago"]]:
		var said: String = LettersView.ago_text(100000 + int(w[0]), 100000)
		t.check(said == String(w[1]), "%d ticks: '%s', want '%s'" % [w[0], said, w[1]])
	t.check(LettersView.ago_text(5, 9) == "just now", "never a time before now")
	for secs in [0.0, 10.0, 60.0, 600.0, 4000.0]:
		for said: String in [LettersView.travel_text(secs), LettersView.road_state_text(secs), LettersView.foot_eta_text("Mia", secs)]:
			t.check(not said.contains(" min"), "real minutes on a letter: '%s'" % said)
	t.check(LettersView.travel_text(600.0) == "about 1 day", LettersView.travel_text(600.0))

func scene_test_r20_a_deal_card_keeps_one_clock(t) -> void:
	var s = TC._world()
	var c = TCD._solo(t, s)
	var cid: int = TC._easy(s)
	TCD._calm(s, c, cid)
	TCD._show(t, c, cid)
	TCD._press(t, c, "OfferAgreement")
	TCD._press(t, c, "SendAgreement")
	for i in 40:                             # a good part of a game day goes by
		s.tick += 200
		c.tick(1)
	c.desk.civs._seen = []
	c.tick()
	var seen := 0
	for l in c.desk.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree():
			continue
		if String(l.name) == "Ago" or String(l.text).ends_with(" ago"):
			seen += 1
			print("SAY r20: ", l.text)
		t.check(not String(l.text).contains(" min ago") and not String(l.text).contains(" h ago"), "real time on the page: '%s'" % l.text)
	t.check(seen > 0, "the card says when it was sent")
	c.host.queue_free()

# --- row 21: a finished top building said "Level 5 of 7" and named a level nobody can reach ---

func test_r21_the_top_level_is_one_you_can_reach(t) -> void:
	var w: Array = LV.new()._arena(4242)
	var c = w[1]
	var b: Dictionary = LV.new()._built(c, w[2], "house", 8, 0)
	c.tech.sandbox = false
	# what the research rule itself lets through: everything researched that a stage can open here
	c.tech.chartered = true
	var reach := 0
	for l in range(1, Levels.max_level("house") + 1):
		var ok := true
		for g in Levels.gate_techs("house", l):
			ok = ok and (c.tech.unlocked(g) or c.tech.stage_open(c.tech.node_stage(g)))
		if not ok:
			break
		reach = l
	t.check(reach >= 1 and reach < Levels.max_level("house"), "outside a sandbox the levels stop at %d of %d" % [reach, Levels.max_level("house")])
	c.tech.chartered = false
	b.lv = 1
	var st: Dictionary = LevelsPanel.state(c, b)
	t.check(String(st.head) == "Level 1 of %d" % reach, "a new house, no charter yet: '%s'" % st.head)
	b.lv = reach
	st = LevelsPanel.state(c, b)
	print("SAY r21: ", st.head, " / ", st.lines)
	t.check(String(st.head) == "Level %d of %d" % [reach, reach] and String(st.mode) == "top" and String(st.button) == "", "finished: '%s' mode %s button '%s'" % [st.head, st.mode, st.button])
	t.check("Top level: it can't go higher." in st.lines and not "L%d" % (reach + 1) in " ".join(st.lines), "no promise of L%d: %s" % [reach + 1, st.lines])
	# a sandbox opens them all
	c.tech.sandbox = true
	st = LevelsPanel.state(c, b)
	t.check(String(st.head) == "Level %d of %d" % [reach, Levels.max_level("house")] and String(st.mode) != "top", "sandbox: '%s' mode %s" % [st.head, st.mode])
	c.tech.sandbox = false
	# a building that already stands higher is never "Level 7 of 5"
	b.lv = Levels.max_level("house")
	st = LevelsPanel.state(c, b)
	t.check(String(st.head) == "Level %d of %d" % [b.lv, b.lv], "'%s'" % st.head)

# --- row 25: "<name>'s army is here" was said on the beach, 217 tiles from Home ---

func test_r25_the_army_is_here_only_at_the_town(t) -> void:
	var sea := TCL.new()
	var w: Array = sea._angry(t, CivWar.St.MARCH)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	t.check(TW._go(t, s, s.tick + 9 * Defs.DAY_TICKS, cid, CivWar.St.HERE), "they come")
	t.check(_army_words(s, cid, 217).contains("'s army is at sea, 217 tiles away: "), "off the coast: '%s'" % _army_words(s, cid, 217))
	t.check(sea._to(t, s, cid, Landing.Ph.ASHORE), "they land")
	var n := int(s.civ_war.host_info(cid).soldiers)
	var near: int = ArmyBanner.TOWN_TILES
	print("SAY r25: ", _army_words(s, cid, 217), " / ", _army_words(s, cid, near))
	t.check(_army_words(s, cid, 217).ends_with("'s army has landed 217 tiles away: %d soldiers" % n), "on the beach: '%s'" % _army_words(s, cid, 217))
	t.check(_army_words(s, cid, near + 1).contains("has landed %d tiles away" % (near + 1)), "just outside the town")
	t.check(_army_words(s, cid, near).ends_with("'s army is here: %d soldiers" % n), "at the town: '%s'" % _army_words(s, cid, near))

## The card's words with Home `far` tiles from their first squad leader.
static func _army_words(s, cid: int, far: int) -> String:
	var info: Dictionary = s.civ_war.host_info(cid)
	var home: Vector2i = s.colony.home
	s.colony.home = ArmyBanner.spot(s, info) + Vector2i(far, 0)
	var said := ArmyBanner.words(s, 0, info)
	s.colony.home = home
	return said
