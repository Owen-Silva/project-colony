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
const WholeRows = preload("res://ui/whole_rows.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const ST = preload("res://tests/test_stage2.gd")

## Where TCD._solo hangs its desk: a window of our own size.
class At extends RefCounted:
	var root

## The desk in a window of `size`, at the scale the game gives that window. Free it with _shut.
static func _desk_at(t, s, size: Vector2i):
	var vp := SubViewport.new()
	vp.size = size
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	t.root.add_child(vp)
	GameTheme.ui_scale = GameTheme.scale_for(size)
	var at := At.new()
	at.root = vp
	return TCD._solo(at, s)

static func _shut(c, keep: int) -> void:
	c.host.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Lay a tree out now, the way the engine does before a frame (a test never gets that frame).
static func _lay(n: Node, times := 4) -> void:
	for i in times:
		_sort(n)

static func _sort(n: Node) -> void:
	if n is Container:
		(n as Control).get_minimum_size()      # a ScrollContainer learns its length here
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
		(n as Container).sort_children.emit()
	for ch in n.get_children():
		_sort(ch)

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
	var keep_k: int = GameTheme.ui_scale
	var c = _desk_at(t, s, Vector2i(1280, 720))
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
		_lay(c.desk.panel)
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
	_shut(c, keep_k)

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

# --- row 26: the list of earlier offers was cut through a line of text at its bottom edge ---

func scene_test_r26_no_offer_is_cut_through_its_text(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = TC._world()
	var c = _desk_at(t, s, Vector2i(1280, 720))
	var cid: int = TC._easy(s)
	TCD._calm(s, c, cid)
	TCD._show(t, c, cid)
	var other: int = s.civs.civ_ids().filter(func(x): return x != cid)[0]
	for k in [Diplo.PEACE, Diplo.TRADE, Diplo.MAP]:       # three offers of theirs, each answered with other terms
		TCD._calm(s, c, cid)
		var d: Dictionary = TCD._theirs(s, c, cid, k, other)
		TCD._press(t, c, "CounterCiv", c.card(d.id))
		TCD._press(t, c, "DaysLess1")
		TCD._press(t, c, "SendAgreement")
		TCD._press(t, c, "TakeBackCiv", c.card(TCD._last(s, c, cid).id))
	var list: Container = c.desk.civs.list
	var sc := list.get_parent() as ScrollContainer
	_lay(c.desk.panel)
	WholeRows.flush()
	var far := int(sc.get_v_scroll_bar().max_value - sc.size.y)
	t.check(sc.size.y > 40.0 and far > 40, "a list %d px high that scrolls %d px" % [sc.size.y, far])
	var cut := {}
	var least := 9999
	for at in range(0, maxi(far, 0) + 1, 3):
		sc.scroll_vertical = at
		WholeRows.flush()
		var drawn := 0
		for l: Label in list.find_children("*", "Label", true, false):
			if not l.is_visible_in_tree() or l.text == "":
				continue
			var y := 0.0
			var a := 1.0
			var n: Control = l
			while n != list:
				y += n.position.y
				a *= n.modulate.a
				n = n.get_parent()
			y -= at
			if a <= 0.0 or y + l.size.y <= 0.5 or y >= sc.size.y - 0.5:
				continue
			drawn += 1
			if y < -0.5 or y + l.size.y > sc.size.y + 0.5:
				cut["'%s' at scroll %d" % [l.text, at]] = true
		least = mini(least, drawn)
	t.check(cut.is_empty(), "%d lines drawn cut in half: %s" % [cut.size(), cut.keys().slice(0, 4)])
	t.check(least > 0, "at every place something is shown (%d lines at least)" % least)
	_shut(c, keep)

# --- row 23: stone stood at a red 0 with a quarry working, and nothing said who took it ---

func scene_test_r23_the_stone_count_says_who_used_it(t) -> void:
	var st := ST.new()
	var s = st._sim()
	var c = s.colony
	var stone: int = Defs.Res.STONE
	var cut: int = Defs.Res.CUT_STONE
	st._build(t, s, "storage")
	var id: int = st._build(t, s, "mason")
	st._staff(s, id, 2)
	st._cheat(s, "give", ["stone", 40])
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	hud.refresh(s, 0)
	t.check((hud._res_chips[stone] as Control).tooltip_text == "Stone", "nobody used any yet: '%s'" % (hud._res_chips[stone] as Control).tooltip_text)
	var had: int = st._total(s, stone, id)
	st._run_day(s, 3000)
	var used: int = had - st._total(s, stone, id)     # nothing else is built or paved here
	t.check(used > 0 and int(c.produced[cut]) * 2 == used, "the mason took %d stone for %d cut stone" % [used, c.produced[cut]])
	var want := "The mason has turned %d stone into %d cut stone." % [used, c.produced[cut]]
	hud.poll_now()
	hud.refresh(s, 0)
	var tip: String = (hud._res_chips[stone] as Control).tooltip_text
	print("SAY r23: ", tip.replace("\n", " / "))
	t.check(tip.contains(want), "the stone count: '%s', want '%s'" % [tip, want])
	t.check(not (hud._res_chips[Defs.Res.LOGS] as Control).tooltip_text.contains("stone"), "only the stone count says it")
	c.stock[stone] = 0                                # out of stone: the red 0 says it too
	hud.poll_now()
	hud.refresh(s, 0)
	t.check(hud.pinned.has(stone), "stone is short: %s" % [hud.pinned])
	t.check(String(hud._tick_row.tooltip_text).contains(want), "the red 0: '%s'" % hud._tick_row.tooltip_text)
	c.produced[cut] += 5                              # and it keeps up while stone stays at 0
	hud.poll_now()
	hud.refresh(s, 0)
	t.check(String(hud._tick_row.tooltip_text).contains("turned %d stone" % (used + 10)), "ten more: '%s'" % hud._tick_row.tooltip_text)
	hud.free()

## Every workshop the hover counts takes stone, no other building does, and each is the only maker of what it makes.
func test_r23_the_list_of_stone_users_is_whole(t) -> void:
	var makers := {}
	var takers: Array = []
	var kinds: Array = []
	for tab: Dictionary in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_MODERN, Defs.BUILDINGS_JOBS, Defs.BUILDINGS_BRIDGE,
			Defs.BUILDINGS_ARMY, Defs.BUILDINGS_OUTPOST, Defs.transport_rows()]:
		kinds.append_array(tab.keys())
	for kind: String in kinds:
		var d: Dictionary = Defs.bdef(kind)
		var jobs: Array = (d.get("crafts", []) as Array).map(func(q): return {"in": q["in"], "out": q.out, "arms": q.get("arms", false)})
		if d.has("craft"):
			jobs.append({"in": d.craft.get("ins", []), "out": d.craft.out, "arms": false})
		if d.has("recipe"):
			jobs.append({"in": [[d.recipe["in"], d.recipe.in_n]], "out": d.recipe.out, "arms": false})
		for j in jobs:
			if (j["in"] as Array).any(func(q): return int(q[0]) == Defs.Res.STONE) and not kind in takers:
				takers.append(kind)
			if j.out is int and not j.arms:
				var m: Dictionary = makers.get_or_add(int(j.out), {})
				m[kind] = true
	takers.sort()
	var said: Array = ColonyHud.STONE_USERS.duplicate()
	said.sort()
	t.check(takers == said, "they take stone: %s, the hover counts %s" % [takers, said])
	for good in [Defs.Res.CUT_STONE, Defs.Res.BRICKS, Defs.Res.CONCRETE, Defs.Res.GLASS]:
		t.check(makers.get(good, {}).size() == 1, "%s has one maker: %s" % [Defs.RES_NAMES[good], makers.get(good, {}).keys()])
