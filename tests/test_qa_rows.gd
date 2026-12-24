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
const TDS = preload("res://tests/test_diplo_screen.gd")
const TD = preload("res://tests/test_deals.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")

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
	var c = TCD._solo(at, s)
	_scaled(c.desk)
	return c

## A themed page takes the scale of the main window while it is made (64 x 64 in the tests: 1) and its own window's one
## frame later. Give it that now, or every window here would be looked at with the text of a phone.
static func _scaled(n: Node) -> void:
	if n is GameTheme.Scaler:
		n._check()
	for ch in n.get_children():
		_scaled(ch)

static func _shut(c, keep: int) -> void:
	_gone(c.host.get_parent(), keep)

## Out of the tree at once: its pages would set their own scale again at the end of this frame, for the next test.
static func _gone(vp: Node, keep: int) -> void:
	vp.get_parent().remove_child(vp)
	vp.queue_free()
	GameTheme.ui_scale = keep

## Lay a tree out now, the way the engine does before a frame (a test never gets that frame). A label breaks its lines
## again for a new width only when it is drawn or asked for them: without the question a new letter kept the height of one line.
static func _lay(n: Node, times := 4) -> void:
	for i in times:
		_sort(n)

static func _sort(n: Node) -> void:
	if n is Label:
		(n as Label).get_line_count()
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
	var keep_k: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(640, 360), Vector2i(393, 852), Vector2i(320, 568)]:
		var s = TC._world()
		var c = _desk_at(t, s, size)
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
			_see(c)
			var wide: float = c.desk.panel.get_combined_minimum_size().x
			t.check(size.x < 640 or wide <= 516.0 * GameTheme.ui_scale, "%s, %s: the desk needs %d px, over the minimap" % [size, Diplo.KINDS[k], wide])
			var row = c.find("Row_0")
			for nm in ["Kind", "Side", "Often", "Good"]:
				var o = row.find_child(nm, true, false) as OptionButton
				if o == null:
					continue
				var room: float = o.size.x
				o.clip_text = false          # what it needs to show its words whole
				var keep: int = o.selected
				for i in o.item_count:
					o.select(i)
					seen += 1
					t.check(o.get_minimum_size().x <= room, "%s, %s, %s: '%s' needs %d px and has %d" % [size, Diplo.KINDS[k], nm, o.text, o.get_minimum_size().x, room])
				o.select(keep)
				o.clip_text = true
			t.check(row.get_combined_minimum_size().x <= f.scroll.size.x, "%s, %s: the row fits its list (%d of %d)" % [size, Diplo.KINDS[k], row.get_combined_minimum_size().x, f.scroll.size.x])
		t.check(seen > 20, "%s: %d choices looked at" % [size, seen])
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

## Lane kept-fix: the level strips where you build, the dock's and the picker's, name no higher level either.
func scene_test_r21_the_level_strips_stop_there_too(t) -> void:
	var w: Array = LV.new()._arena(4242)
	var s = w[0]
	var tech = w[1].tech
	tech.sandbox = false
	var dock = load("res://ui/build_dock.gd").new()
	var inv = load("res://ui/inventory.gd").new()
	t.root.add_child(dock)
	t.root.add_child(inv)
	dock.refresh(s)
	inv.open(s)
	var cut := 0
	for on in [false, true, false]:       # the sandbox opens them all, and takes them back
		tech.sandbox = on
		dock.refresh(s)
		inv.refresh(s)
		for id: String in ["stone_house", "warehouse", "woodcutter", "farm"]:
			var most: int = Levels.max_level(id)
			var top: int = most if on else _reach(tech, id)
			cut += int(top < most)
			var d := _strip(dock._chips.get(id, []))
			t.check(d[0] == top and d[1] == d[2], "dock, %s, sandbox %s: levels up to %d, want %d (%d shown, %d up to there)" % [id, on, d[0], top, d[1], d[2]])
			inv.show_levels(id)
			d = _strip(inv.lv_chips)
			t.check(d[0] == top and d[1] == d[2], "picker, %s, sandbox %s: levels up to %d, want %d (%d shown, %d up to there)" % [id, on, d[0], top, d[1], d[2]])
	t.check(cut >= 4, "outside a sandbox %d of the strips stop early" % cut)
	# a building held at a level from higher up (copied from one that stands) keeps its chip
	dock.set_hand("stone_house", Levels.max_level("stone_house"))
	t.check(_strip(dock._chips["stone_house"])[0] == Levels.max_level("stone_house"), "the level in the hand is on the strip")
	dock.set_hand("stone_house", 3)
	t.check(_strip(dock._chips["stone_house"])[0] == _reach(tech, "stone_house"), "and gone again with it")
	for n: Node in [dock, inv]:
		t.root.remove_child(n)
		n.free()

## The highest level the research rule itself lets through once everything that a stage can open here is researched.
static func _reach(tech, kind: String) -> int:
	for l in range(Levels.base_level(kind) + 1, Levels.max_level(kind) + 1):
		for g in Levels.gate_techs(kind, l):
			if not tech.unlocked(g) and tech.node_stage(g) > Tech.STAGE_OPEN_MAX:
				return l - 1
	return Levels.max_level(kind)

## A strip's [highest level shown, chips shown, chips up to that level].
static func _strip(chips: Array) -> Array:
	var shown: Array = chips.filter(func(ch): return (ch[0] as Button).visible).map(func(ch): return int(ch[2]))
	var top: int = shown.max() if not shown.is_empty() else -1
	return [top, shown.size(), chips.filter(func(ch): return int(ch[2]) <= top).size()]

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
			if y < -0.5:                              # at the bottom a line may be cut: it says the list goes on (lane edge-032)
				cut["'%s' at scroll %d" % [l.text, at]] = true
		least = mini(least, drawn)
	t.check(cut.is_empty(), "%d lines drawn cut in half at the top: %s" % [cut.size(), cut.keys().slice(0, 4)])
	t.check(least > 0, "at every place something is shown (%d lines at least)" % least)
	_shut(c, keep)

# --- row 25, seen in its pictures: the army's card was 330 px wide in a 320 px window ---

func scene_test_army_card_stays_inside_a_narrow_window(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(320, 568), Vector2i(393, 852), Vector2i(1280, 720)]:
		var m = Help.new()._main_at(t, size)
		var gc = load("res://ui/goal_cards.gd").attach(m)
		gc.auto_refresh = false
		gc.placed = Rect2()                 # not shown
		_scaled(m.get_parent())             # the goal cards guessed the scale of the main window (64 x 64)
		t.check(GameTheme.ui_scale == GameTheme.scale_for(size), "%s is looked at with its own scale (%d)" % [size, GameTheme.ui_scale])
		var box = m.hud.army_banner
		for x in box.col.get_children():
			box.col.remove_child(x)
			x.queue_free()
		box._row(m.sim, 0, 1, "Kaekhe's army has landed 217 tiles away: 11 soldiers")
		for i in 3:
			m.hud.place_banner(box)
			_lay(box)
		t.check(box.visible, "%s: the card is up" % size)
		var words: Label = box.col.get_child(0).get_node("Words")
		var r: Rect2 = box.get_global_rect()
		t.check(r.position.x >= 0.0 and r.end.x <= size.x, "%s: the card %s is inside the window" % [size, r])
		t.check(r.encloses(words.get_global_rect()) and r.encloses((box.col.get_child(0).get_node("Show") as Control).get_global_rect()),
			"%s: words %s and button inside the card %s" % [size, words.get_global_rect(), r])
		t.check((words.get_line_count() > 1) == (size.x == 320), "%s: %d lines" % [size, words.get_line_count()])
		if size.x == 1280:                  # beside the goal cards, never over their buttons
			var goals := Rect2(12, 120, 336, 552)
			gc.placed = goals
			for i in 3:
				m.hud.place_banner(box)
				_lay(box)
			r = box.get_global_rect()
			t.check(not r.intersects(goals), "the card %s keeps off the goal cards %s" % [r, goals])
			t.check(words.get_line_count() == 2 and r.encloses(words.get_global_rect()), "%d lines at %s in %s" % [words.get_line_count(), words.get_global_rect(), r])
			gc.placed = Rect2()
			for i in 3:
				m.hud.place_banner(box)
				_lay(box)
			t.check(words.get_line_count() == 1, "no goal cards: one line again (%d)" % words.get_line_count())
		m.get_parent().queue_free()        # stays in the tree till then: the next tests' button sounds play in the newest game
		GameTheme.ui_scale = keep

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
	kinds.append_array(Defs.TOWN_PLANTS)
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
	for k: String in ColonyHud.STONE_USERS:
		var row: Dictionary = Defs.bdef(k)
		var good := int(row.recipe.out if row.has("recipe") else row.craft.out)
		t.check(makers.get(good, {}).size() == 1, "%s has one maker: %s" % [Defs.RES_NAMES[good], makers.get(good, {}).keys()])

# --- the Diplomacy desk was wider than a 393 px screen ---

## Let the desk see the window it is in, change what it must and take its new places.
static func _see(c) -> void:
	for i in 3:
		c.tick()
		_lay(c.desk.panel)

## n frames as the game has them: the desk's step, then its layout (_see's four steps have none between them).
static func _frames(c, n := 8) -> void:
	for i in n:
		c.tick(1)
		_lay(c.desk.panel)

## What stands outside the window or past the edge of the desk's own page, from side to side.
static func _past(desk) -> Array:
	var win: Vector2 = desk.root.size
	var pr := Rect2(desk.panel.position, desk.panel.size)
	var bad: Array = []
	if pr.position.x < -0.5 or pr.end.x > win.x + 0.5 or pr.position.y < -0.5 or pr.end.y > win.y + 0.5:
		bad.append("the desk %s in a window of %s" % [pr, win])
	for n: Control in desk.panel.find_children("*", "Control", true, false):
		if not (n is Label or n is BaseButton or n is LineEdit or n is TextEdit) or not n.is_visible_in_tree():
			continue
		var r: Rect2 = n.get_global_rect()
		if r.position.x < desk.panel.global_position.x - 0.5 or r.end.x > desk.panel.global_position.x + pr.size.x + 0.5:
			bad.append("%s '%s' from %d to %d" % [n.name, n.get("text"), r.position.x, r.end.x])
	return bad

static func _places(desk) -> Dictionary:
	var out := {}
	for n: Control in desk.panel.find_children("*", "Control", true, false):
		if n.is_visible_in_tree():
			out[n] = n.get_global_rect()
	return out

func _fits(t, c, what: String) -> void:
	_see(c)
	var bad := _past(c.desk)
	t.check(bad.is_empty(), "%s: %d past the edge: %s" % [what, bad.size(), "; ".join(bad.slice(0, 5))])

func scene_test_desk_civ_page_fits_a_phone(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		var s = TC._world()
		var c = _desk_at(t, s, size)
		var cid: int = TC._easy(s)
		TCD._calm(s, c, cid)
		TCD._show(t, c, cid)
		var other: int = s.civs.civ_ids().filter(func(x): return x != cid)[0]
		var d: Dictionary = TCD._theirs(s, c, cid, Diplo.TRADE, other)
		_fits(t, c, "%s, an offer of theirs" % size)
		TCD._press(t, c, "DeclineCiv", c.card(d.id))      # one offer at a time between us
		TCD._calm(s, c, cid)
		TCD._press(t, c, "OfferAgreement")
		TCD._press(t, c, "AddTerm")
		_fits(t, c, "%s, the agreement form" % size)
		TCD._press(t, c, "SendAgreement")
		_fits(t, c, "%s, sent" % size)
		_shut(c, keep)

func scene_test_desk_player_pages_fit_a_phone(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		TDS.Contract.unbind_net()
		TDS.Contract.me_override = -1
		var s = TD._stocked(t, 751)
		if s == null:
			return
		var vp := SubViewport.new()
		vp.size = size
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		t.root.add_child(vp)
		GameTheme.ui_scale = GameTheme.scale_for(size)
		var at := At.new()
		at.root = vp
		var c = TDS._client(at, s, 0)
		_scaled(vp)
		c.ui.open_deals(1)
		_fits(t, c, "%s, players" % size)
		TDS._press(t, c, "OfferDeal")
		TDS._pick(t, c, "GivePick", "logs")
		TDS._pick(t, c, "WantPick", "stone")
		_fits(t, c, "%s, the deal form" % size)
		TDS._press(t, c, "SendOffer")
		_fits(t, c, "%s, a deal on the page" % size)
		TD._walk_all(s)
		TD._do(s, 1, TD.Commands.deal_counter(s.tick, 1, "stone", 8, "logs", 12, 0, 0, TD.TL._route_for(s, 1, 0)))
		TD._walk_all(s)
		_fits(t, c, "%s, their answer under it" % size)
		var first = c.card(1)
		var under = c.card(2)
		t.check(first != null and under != null, "%s: both offers are on the page" % size)
		if first != null and under != null:
			t.check(under.global_position.x - first.global_position.x == 12.0 and absf(under.get_global_rect().end.x - first.get_global_rect().end.x) < 1.0,
				"%s: the answer stands in from the left (%s under %s)" % [size, under.get_global_rect(), first.get_global_rect()])
		for tab in ["letters", "civs"]:
			c.desk.show_tab(tab)
			_fits(t, c, "%s, %s" % [size, tab])
		c.ui.detach()
		_gone(vp, keep)
	GameTheme.ui_scale = keep

## Lane kept-fix: a player's thread opens at its newest entry on a phone too, follows new ones while its end is in view,
## and stands still while the player reads further up.
func scene_test_desk_thread_jumps_to_its_newest_on_a_phone(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(393, 852), Vector2i(320, 568), Vector2i(1280, 720)]:
		TDS.Contract.unbind_net()
		TDS.Contract.me_override = -1
		var s = TD._stocked(t, 751)
		if s == null:
			return
		for i in 24:
			_mail(s, i)
		var vp := SubViewport.new()
		vp.size = size
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		t.root.add_child(vp)
		GameTheme.ui_scale = GameTheme.scale_for(size)
		var at := At.new()
		at.root = vp
		var c = TDS._client(at, s, 0)
		_scaled(vp)
		c.ui.open_deals(1)
		_frames(c)
		var phone: bool = size.x < 400
		var page: ScrollContainer = c.desk.phone.scroll if phone else c.desk.thread_sc
		t.check(c.desk.phone.on == phone and c.desk.view.shown.size() == 24, "%s: 24 letters (%d), phone page %s" % [size, c.desk.view.shown.size(), c.desk.phone.on])
		t.check(page.get_v_scroll_bar().max_value > page.size.y * 1.5, "%s: the thread is longer than the page (%d in %d)" % [size, page.get_v_scroll_bar().max_value, page.size.y])
		t.check(_newest_in(c, page), "%s: opens at the newest: %s" % [size, _where(c, page)])
		_mail(s, 24)
		_frames(c)
		t.check(c.desk.view.shown.size() == 25 and _newest_in(c, page), "%s: a new letter is followed: %s" % [size, _where(c, page)])
		# further up: a new letter moves nothing
		var up := page.scroll_vertical - int(page.size.y / 2.0)
		page.scroll_vertical = up
		_frames(c)
		t.check(page.scroll_vertical == up and not _newest_in(c, page), "%s: scrolled up to %d (%s)" % [size, up, _where(c, page)])
		_mail(s, 25)
		_frames(c)
		t.check(c.desk.view.shown.size() == 26 and page.scroll_vertical == up, "%s: reading further up, the page stays at %d: %d" % [size, up, page.scroll_vertical])
		# and another look at the player starts at the newest again
		c.desk.select(1)
		_frames(c)
		t.check(_newest_in(c, page), "%s: chosen again: %s" % [size, _where(c, page)])
		if phone:
			# below the thread (its buttons): a new letter does not pull the page up
			page.scroll_vertical = 1 << 24
			_frames(c)
			var low := page.scroll_vertical
			_mail(s, 26)
			_frames(c)
			_frames(c)
			t.check(page.scroll_vertical >= low and _newest_in(c, page), "%s: from the buttons under it: %d, was %d (%s)" % [size, page.scroll_vertical, low, _where(c, page)])
			c.desk.offer_btn.pressed.emit()
			_frames(c)
			_frames(c)
			var f: Rect2 = c.desk.form.box.get_global_rect()
			t.check(c.desk.form.is_open() and (absf(f.position.y - page.global_position.y) <= 1.0 or f.end.y <= page.get_global_rect().end.y + 1.0),
				"%s: the deal form still opens from its top (%s in %s)" % [size, f, page.get_global_rect()])
		c.ui.detach()
		_gone(vp, keep)
	GameTheme.ui_scale = keep

## Lane kept-fix: a page that is still on its way to its newest entry lets go when another page or a form opens.
func scene_test_desk_phone_page_lets_go_of_its_jump(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(393, 852), Vector2i(320, 568)]:
		var r := _thread_at(t, size, 14)
		if r.is_empty():
			return
		var s = r[0]
		var c = r[1]
		var page: ScrollContainer = c.desk.phone.scroll
		_mail(s, 14)
		_frames(c, 1)
		c.desk.show_tab("letters")
		_frames(c)
		t.check(page.get_v_scroll_bar().max_value > page.size.y + 50.0, "%s: the Letters tab is longer than the page (%d in %d)" % [size, page.get_v_scroll_bar().max_value, page.size.y])
		t.check(page.scroll_vertical == 0, "%s: the Letters tab opens at its top: %d" % [size, page.scroll_vertical])
		c.desk.show_tab("players")
		_frames(c)
		_mail(s, 15)
		_frames(c, 1)
		c.desk.offer_btn.pressed.emit()
		_frames(c)
		var f: Rect2 = c.desk.form.box.get_global_rect()
		t.check(c.desk.form.is_open() and (absf(f.position.y - page.global_position.y) <= 1.0 or f.end.y <= page.get_global_rect().end.y + 1.0),
			"%s: a form opened over a new letter shows its top (%s in %s)" % [size, f, page.get_global_rect()])
		c.ui.detach()
		_gone(r[2], keep)
	GameTheme.ui_scale = keep

## Lane kept-fix: a letter that comes in below what the player is reading stays unread until he scrolls down to it.
func scene_test_desk_letter_below_the_page_stays_unread(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(393, 852), Vector2i(320, 568), Vector2i(1280, 720)]:
		var r := _thread_at(t, size, 14)
		if r.is_empty():
			return
		var s = r[0]
		var c = r[1]
		var page: ScrollContainer = c.desk.phone.scroll if size.x < 400 else c.desk.thread_sc
		t.check(s.letters.unread(0) == 0, "%s: opened: all read (%d unread)" % [size, s.letters.unread(0)])
		_mail(s, 14)
		_frames(c)
		t.check(s.letters.unread(0) == 0, "%s: one that is followed is read (%d unread)" % [size, s.letters.unread(0)])
		page.scroll_vertical = 0
		_frames(c)
		_mail(s, 15)
		_mail(s, 16)
		_frames(c, 40)
		t.check(s.letters.unread(0) == 2 and page.scroll_vertical == 0, "%s: two that come in further down are not (%d unread, at %d)" % [size, s.letters.unread(0), page.scroll_vertical])
		page.scroll_vertical = 40
		_frames(c)
		t.check(s.letters.unread(0) == 2, "%s: nor after a step down that does not reach them (%d unread)" % [size, s.letters.unread(0)])
		# down to the first of the two: its end stands at the page's end
		var first: Control = c.desk.view.list.get_child(-2)
		page.scroll_vertical += ceili(first.get_global_rect().end.y - page.get_global_rect().end.y)
		_frames(c)
		t.check(s.letters.unread(0) == 1, "%s: the first one is reached (%d unread)" % [size, s.letters.unread(0)])
		var n0: int = c.host.sent.size()
		page.scroll_vertical = 1 << 24
		_frames(c, 40)
		var reads: Array = c.host.sent.slice(n0).filter(func(q): return String(q.type) == "letter_read")
		t.check(s.letters.unread(0) == 0 and reads.size() == 1, "%s: the end is reached: %d unread, %d messages" % [size, s.letters.unread(0), reads.size()])
		c.ui.detach()
		_gone(r[2], keep)
	GameTheme.ui_scale = keep

## Lane kept-fix: the letter that brings an offer is drawn as the offer's card. It stays unread below the page too, also
## when the offer answers one of mine and its card stands further in.
func scene_test_desk_offer_below_the_page_stays_unread(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(393, 852), Vector2i(320, 568), Vector2i(1280, 720)]:
		var r := _thread_at(t, size, 14)
		if r.is_empty():
			return
		var s = r[0]
		var c = r[1]
		var page: ScrollContainer = c.desk.phone.scroll if size.x < 400 else c.desk.thread_sc
		t.check(s.letters.unread(0) == 0, "%s: opened: all read (%d unread)" % [size, s.letters.unread(0)])
		for what in ["an offer", "an answer to mine"]:
			page.scroll_vertical = 0
			_frames(c)
			var id: int = s.deals.next_id if s.deals != null else 1
			if what == "an offer":
				TD._offer(s, 1, 0, "stone", 8, "logs", 10)
			else:
				var mine: int = TD._offer(s, 0, 1, "logs", 10, "stone", 8)
				TD._walk_all(s)
				id = s.deals.next_id
				TD._do(s, 1, TD.Commands.deal_counter(s.tick, mine, "stone", 8, "logs", 12, 0, 0, TD.TL._route_for(s, 1, 0)))
			TD._walk_all(s)
			_frames(c, 40)
			var card: Control = c.card(id)
			t.check(card != null, "%s, %s: offer %d has a card" % [size, what, id])
			if card == null:
				continue
			t.check((card.get_parent() == c.desk.view.list) == (what == "an offer"), "%s, %s: the card stands in %s" % [size, what, card.get_parent()])
			t.check(card.get_global_rect().end.y > page.get_global_rect().end.y + 40.0, "%s, %s: it lies below the page (%s in %s)" % [size, what, card.get_global_rect(), page.get_global_rect()])
			t.check(s.letters.unread(0) == 1 and page.scroll_vertical == 0, "%s, %s: below the page it is not read (%d unread, at %d)" % [size, what, s.letters.unread(0), page.scroll_vertical])
			var n0: int = c.host.sent.size()
			page.scroll_vertical += ceili(card.get_global_rect().end.y - page.get_global_rect().end.y)
			_frames(c, 40)
			var reads: Array = c.host.sent.slice(n0).filter(func(q): return String(q.type) == "letter_read")
			t.check(s.letters.unread(0) == 0 and reads.size() == 1, "%s, %s: reached: %d unread, %d messages" % [size, what, s.letters.unread(0), reads.size()])
		c.ui.detach()
		_gone(r[2], keep)
	GameTheme.ui_scale = keep

## A desk in a window of `size` at player 1's thread with n letters: [sim, client, window], [] = no world.
static func _thread_at(t, size: Vector2i, n: int) -> Array:
	TDS.Contract.unbind_net()
	TDS.Contract.me_override = -1
	var s = TD._stocked(t, 751)
	if s == null:
		return []
	for i in n:
		_mail(s, i)
	var vp := SubViewport.new()
	vp.size = size
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	t.root.add_child(vp)
	GameTheme.ui_scale = GameTheme.scale_for(size)
	var at := At.new()
	at.root = vp
	var c = TDS._client(at, s, 0)
	_scaled(vp)
	c.ui.open_deals(1)
	_frames(c)
	return [s, c, vp]

## Letter number i from player 1 to player 0, delivered.
static func _mail(s, i: int) -> void:
	TD._do(s, 1, TD.Commands.letter(s.tick, 0, "Letter number %d. %s" % [i, "The road past the mill is open again. ".repeat(5)], "", 0, TD.TL._route_for(s, 1, 0)))
	TD._walk_all(s)

## The last entry of the thread stands inside the page, whole.
static func _newest_in(c, page: ScrollContainer) -> bool:
	var r: Rect2 = c.desk.view.list.get_child(-1).get_global_rect()
	var p := page.get_global_rect()
	return r.size.y > 0.0 and r.position.y >= p.position.y - 1.0 and r.end.y <= p.end.y + 1.0

static func _where(c, page: ScrollContainer) -> String:
	return "entry %s, page %s, at %d" % [c.desk.view.list.get_child(-1).get_global_rect(), page.get_global_rect(), page.scroll_vertical]

## Row 20's game hours made the trip line longer than "about 4 min": the card, and with it the desk, grew over the minimap.
func scene_test_r20_a_long_trip_keeps_the_desk_its_width(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		TDS.Contract.unbind_net()
		TDS.Contract.me_override = -1
		var s = TD._stocked(t, 751)
		if s == null:
			return
		var vp := SubViewport.new()
		vp.size = size
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		t.root.add_child(vp)
		GameTheme.ui_scale = GameTheme.scale_for(size)
		var at := At.new()
		at.root = vp
		TD._do(s, 0, TD.Commands.deal_offer(s.tick, 1, "logs", 10, "stone", 8, 0, 0, TD.TL._route_for(s, 0, 1)))
		TD._walk_all(s)
		TD._do(s, 1, TD.Commands.deal_counter(s.tick, 1, "stone", 8, "logs", 12, 0, 0, TD.TL._route_for(s, 1, 0)))
		TD._walk_all(s)
		var c = TDS._client(at, s, 0)
		_scaled(vp)
		c.ui.open_deals(1)
		_see(c)
		var trip: Label = c.card(2).find_child("Trip", true, false)
		for words in [trip.text, "The trip takes about 2 days 10 game hours on foot."]:
			trip.text = words
			_lay(c.desk.panel)
			var wide: float = c.desk.panel.get_combined_minimum_size().x
			t.check(trip.text != "" and wide <= 516.0 * GameTheme.ui_scale, "%s: the desk needs %d px for '%s'" % [size, wide, words])
		c.ui.detach()
		_gone(vp, keep)
	GameTheme.ui_scale = keep

## A computer's window has the desk as it always was, also after a turn as a narrow one.
func scene_test_desk_is_the_same_on_a_computer(t) -> void:
	var keep: int = GameTheme.ui_scale
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(640, 360)]:
		var s = TC._world()
		var c = _desk_at(t, s, size)
		var k: int = GameTheme.ui_scale
		t.check(k == GameTheme.scale_for(size), "%s: drawn at scale %d" % [size, k])
		var cid: int = TC._easy(s)
		TCD._calm(s, c, cid)
		TCD._show(t, c, cid)
		TCD._press(t, c, "OfferAgreement")
		_see(c)
		t.check(c.desk.panel.size.x == 516.0 * k, "%s: the desk is %d wide" % [size, c.desk.panel.size.x])
		t.check(not c.desk.phone.on and c.desk.phone.scroll == null and not EconPhone.touched(c.desk.panel), "%s: no phone part was made" % size)
		if k == 1:
			var was := _places(c.desk)
			var vp: SubViewport = c.host.get_parent()
			vp.size = Vector2i(393, 852)
			_fits(t, c, "made narrow")
			t.check(c.desk.phone.on, "narrow: the phone page is on")
			t.check(c.desk.close_btn.size.y >= EconPhone.THUMB_ART, "narrow: the Close button is %d px high" % c.desk.close_btn.size.y)
			vp.size = size
			_see(c)
			_see(c)
			var now := _places(c.desk)
			var moved: Array = []
			for n in was:
				if not now.has(n) or not (now[n] as Rect2).is_equal_approx(was[n]):
					moved.append("%s %s, now %s" % [n.name, was[n], now.get(n, "gone")])
			t.check(moved.is_empty() and now.size() == was.size(), "wide again: %d of %d parts moved: %s" % [moved.size(), was.size(), moved.slice(0, 5)])
		_shut(c, keep)
