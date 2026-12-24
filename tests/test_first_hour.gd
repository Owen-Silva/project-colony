extends RefCounted
## Lane first-hour (12-23): what a new friend trips over in the first hour. Rows of research/qa-1223-play.md.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Charter = preload("res://sim/charter.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const CE = preload("res://sim/econ/commands_econ.gd")

const LOGS := Defs.Res.LOGS
const PLANKS := Defs.Res.PLANKS

static func _world(seed: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	return s

## Row 2: who takes the landing's logs. Each grant is printed; nobody else may take one while the player does nothing,
## and the one line of news tells the true sum.
func test_landing_logs_go_to_the_first_shelters(t) -> void:
	for seed in [1, 7]:
		var s = _world(seed)
		var c = s.colony
		while c.cit.household_ids().size() == 0 and s.tick < 1800:
			s.step()
		var start: int = int(c.cit.pub[LOGS])
		print("FIRSTHOUR seed %d: %d people landed at tick %d with %d public logs" % [seed, c.agents.size(), s.tick, start])
		t.check(start == c.agents.size() * int(DC.SUPPLY_PER_HEAD[LOGS]), "the landing brings %d logs a head" % int(DC.SUPPLY_PER_HEAD[LOGS]))
		var was := {}
		var took := 0
		var other := 0
		var news: Array = []
		var seen := 0
		var last: int = start
		while s.tick < 5 * 60 * Defs.TICK_RATE:
			s.events.clear()
			s.event_to.clear()
			for h in c.cit.household_ids():
				was[int(h)] = int(c.cit.hh.granted[h])
			var before: int = int(c.cit.pub[LOGS])
			s.step()
			var drop: int = before - int(c.cit.pub[LOGS])
			var got := PackedStringArray()
			for h in c.cit.household_ids():
				if int(c.cit.hh.granted[h]) == 1 and int(was.get(int(h), 0)) == 0:
					got.append("Family %d" % int(c.cit.hh.crest[h]))
			if drop > 0:
				if got.is_empty():
					other += drop
					print("FIRSTHOUR   tick %d: %d logs left the store, not a grant" % [s.tick, drop])
				elif news.is_empty():
					took += drop
				if not got.is_empty():
					print("FIRSTHOUR   tick %d: shelter grant, %d logs to %s, %d left" % [s.tick, drop, ", ".join(got), int(c.cit.pub[LOGS])])
			for e in s.events:
				if String(e).contains("logs for their first shelters"):
					news.append(String(e))
					print("FIRSTHOUR   tick %d news: %s" % [s.tick, e])
			seen += 1
			last = int(c.cit.pub[LOGS])
			# The build cards read the public share, never the families' logs.
			if s.tick % 300 == 0:
				var cost := [0]
				cost[0] = last + 1
				t.check(not BuildDock.can_afford(s, cost), "a card for %d logs is not affordable with %d public" % [last + 1, last])
				cost[0] = last
				t.check(BuildDock.can_afford(s, cost), "a card for the %d public logs is" % last)
		t.check(other == 0, "only the shelter grants took logs (%d taken by others)" % other)
		t.check(took > 0 and news.size() == 1, "one line of news (%d), %d logs taken" % [news.size(), took])
		if news.size() == 1:
			t.check(String(news[0]).contains("took %d logs" % took), "the news tells the true sum %d: %s" % [took, news[0]])

## The first woodcutter can always be paid: while the player does nothing a shelter grant leaves its logs in the public
## store (some families wait), a woodcutter placed after a minute gets its logs and stands, and then a family that
## waited gets its grant.
func test_first_woodcutter_stays_affordable(t) -> void:
	var cost: int = int(Defs.bdef("woodcutter").cost[LOGS])
	var served := 0
	for seed in [1, 7]:
		var s = _world(seed)
		var c = s.colony
		while c.cit.household_ids().size() == 0 and s.tick < 1800:
			s.step()
		var low: int = int(c.cit.pub[LOGS])
		while s.tick < 60 * Defs.TICK_RATE:
			s.step()
			low = mini(low, int(c.cit.pub[LOGS]))
		t.check(low >= cost, "seed %d: the grants leave a woodcutter's %d logs (lowest %d)" % [seed, cost, low])
		t.check(BuildDock.can_afford(s, Defs.bdef("woodcutter").cost), "seed %d: the woodcutter card is affordable after a minute" % seed)
		var some := 0
		for h in c.cit.household_ids():
			some += int(c.cit.hh.granted[h])
		t.check(some >= 3 and some < c.cit.household_ids().size(), "seed %d: most families still get their shelter, some wait (%d grants)" % [seed, some])
		var p := Sandbox._spot(s, "woodcutter", c.home)
		t.check(p.x >= 0, "seed %d: a spot for the woodcutter" % seed)
		var id: int = c.next_id
		s.enqueue(Commands.place(s.tick, "woodcutter", p.x, p.y))
		s.step()
		var b = c.building(id)
		t.check(b != null and String(b.kind) == "woodcutter", "seed %d: the woodcutter site is placed" % seed)
		if b == null:
			continue
		var paid := -1
		while s.tick < 8 * 60 * Defs.TICK_RATE and paid < 0:
			s.step()
			if int(b.delivered[LOGS]) >= cost or b.done:
				paid = s.tick
		t.check(paid > 0, "seed %d: the site gets its %d logs (tick %d, has %d)" % [seed, cost, paid, int(b.delivered[LOGS])])
		# Its logs are in: nothing is kept back any more. The store gets logs, a family that waited gets its grant.
		var wait := -1
		for h in c.cit.household_ids():
			if int(c.cit.hh.granted[h]) == 0 and int(c.cit.hh.home[h]) == 0:
				wait = int(h)
				break
		print("FIRSTWOOD seed %d: lowest %d, %d grants in the first minute, logs in at tick %d, waiting family %d" % [seed, low, some, paid, wait])
		t.check(c.cit._woodcutter_keep() == 0, "seed %d: nothing is kept back once the logs are in" % seed)
		if wait < 0:
			continue
		var add: int = mini(cost - 1, int(c.storage_free()))
		c.cit.deposit(0, LOGS, add)
		c.stock[LOGS] += add
		var end: int = s.tick + 5 * 60 * Defs.TICK_RATE
		while s.tick < end and int(c.cit.hh.granted[wait]) == 0 and int(c.cit.hh.home[wait]) == 0:
			s.step()
		served += int(int(c.cit.hh.granted[wait]) == 1)
		t.check(int(c.cit.hh.granted[wait]) == 1 or int(c.cit.hh.home[wait]) != 0, "seed %d: the family that waited is served" % seed)
	t.check(served > 0, "a family that waited got its grant in the end (%d)" % served)

## Row 4: a family's house site lacks planks while the town store holds plenty. The site says so and what opens the
## store, and doing that (the real charter command at the Town Hall) really gets the house built.
func test_waiting_family_site_says_what_helps(t) -> void:
	var s = _world(31)
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	Sandbox.enable(s, false)
	c.instant_build = false
	var hid: int = int(c.cit.household_ids()[0])
	var spot := Vector2i(-1, -1)
	for off: Vector2i in c._rings(24):
		if s.placement_error("house", c.home.x + off.x, c.home.y + off.y) == "":
			spot = Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
			break
	t.check(spot.x >= 0, "a spot for the family's house")
	var bid: int = int(c.cit_host.cit_place("house", spot.x, spot.y, hid))
	t.check(bid > 0, "the family's site stands (%d)" % bid)
	if bid <= 0:
		return
	c.cit.hh.plan_kind[hid] = "house"
	c.cit.hh.plan_site[hid] = bid
	c.cit.hh.plan_state[hid] = DC.Plan.SUPPLYING
	_set_public(c, PLANKS, 81)
	_set_public(c, LOGS, 90)
	c.cit.transfer(0, hid, LOGS, 45)
	var end: int = s.tick + Defs.DAY_TICKS / 2
	while s.tick < end:
		s.step()
		for h in c.cit.household_ids():      # no family holds planks: nothing to swap at the market
			var n: int = c.cit.hh.claim(h, PLANKS)
			if n > 0:
				c.cit.transfer(h, 0, PLANKS, n)
	var b = c.building(bid)
	t.check(b != null and not b.done, "half a day on the site still stands")
	if b == null:
		return
	var said: String = ViewApi.site_wait(s, bid)
	print("FIRSTHOUR site before the charter: %s | public planks %d, delivered %s" % [said, int(c.cit.pub[PLANKS]), str(b.delivered)])
	var miss: int = int(Defs.bdef("house").cost[PLANKS]) - int(b.delivered[PLANKS])
	t.check(said.contains("Waits for") and said.contains("%d planks" % miss), "it says what is missing (%d planks): %s" % [miss, said])
	t.check(said.contains("sign the town charter"), "and what the player can do: %s" % said)
	s.enqueue(CE.charter(s.tick))
	s.step()
	t.check(Charter.chartered(c), "the charter is signed")
	end = s.tick + 2 * Defs.DAY_TICKS
	var t0: int = s.tick
	while s.tick < end:
		s.step()
		b = c.building(bid)
		if b == null or b.done:
			break
	print("FIRSTHOUR site %d ticks after the charter: %s, planks %s of 30 | %s" % [s.tick - t0, "gone" if b == null else ("done" if b.done else "standing"),
		"-" if b == null else str(b.delivered[PLANKS]), ViewApi.site_wait(s, bid)])
	t.check(b != null and bool(b.done), "the advice helps: the family's house is finished after the charter")

## Lead's review C1 + C2: a site's words stay true after the charter (the goods may still lie in the town store) and when
## the family that owned it is gone (nobody is told to make or buy anything for a family that is no more).
func test_site_words_after_the_charter_and_for_a_gone_family(t) -> void:
	var s = _world(31)
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	Sandbox.enable(s, false)
	c.instant_build = false
	var hid: int = int(c.cit.household_ids()[0])
	var bid := 0
	for off: Vector2i in c._rings(24):
		if s.placement_error("house", c.home.x + off.x, c.home.y + off.y) == "":
			bid = int(c.cit_host.cit_place("house", posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y, hid))
			break
	t.check(bid > 0, "a family's house site stands")
	if bid <= 0:
		return
	_set_public(c, PLANKS, 0)
	for r in Defs.RES_COUNT:
		c.cit.transfer(hid, 0, r, c.cit.held(hid, r))
	_set_public(c, PLANKS, 0)
	t.check(ViewApi.site_wait(s, bid).contains("The family must"), "a living family is told what to do: %s" % ViewApi.site_wait(s, bid))
	var b = c.building(bid)
	b["own"] = 987654          # no such family any more
	var gone: String = ViewApi.site_wait(s, bid)
	t.check(gone.contains("Its family is gone") and not gone.contains("must"), "a gone family is told nothing: %s" % gone)
	b["own"] = hid
	c.cit.chartered = true
	for r in Defs.RES_COUNT:
		_set_public(c, r, maxi(int(c.cit.pub[r]), 500))
	var said: String = ViewApi.site_wait(s, bid)
	t.check(said.contains("in the town store or on the way"), "all goods in the open store: %s" % said)
	_set_public(c, PLANKS, 0)
	said = ViewApi.site_wait(s, bid)
	t.check(said.contains("Make or buy more for the town store"), "the open store is short: %s" % said)

static func _set_public(c, r: int, n: int) -> void:
	var d: int = n - int(c.cit.pub[r])
	if d > 0:
		c.cit.deposit(0, r, d)
		c.stock[r] += d
	elif d < 0:
		c.cit.take(0, r, -d)
		c.stock[r] += d

## Row 5: a building or road refused far from home says the rule with its number and the way home.
## Red without main.gd `refusal_words` ("Can't build here: too far from the colony").
func scene_test_too_far_says_the_rule_and_the_way_home(t) -> void:
	var m = t._new_main()
	var s = m.sim
	var home: Vector2i = s.colony.home
	var rule := "You can build within %d tiles of your own landing place." % Defs.COLONY_RADIUS
	m.begin_build("shelter")
	m.ghost_tile = Vector2i(Defs.wrap_x(home.x + Defs.COLONY_RADIUS + 20), home.y)
	t.check(not m.try_place() and m.hud._toast == rule, "from home: '%s'" % m.hud._toast)
	s.hero_x = Defs.wrap_x(home.x + 200) * Defs.SUB
	s.hero_y = home.y * Defs.SUB
	t.check(not m.try_place() and m.hud._toast == rule + " Home is 200 tiles to the west.", "200 tiles east: '%s'" % m.hud._toast)
	t.check(m.refusal_words("blocked", "Can't lay road: ") == "Can't lay road: blocked", "other refusals as they were")
	m.queue_free()

# --- Rows 9 to 15: the small ones ---

const GameTheme = preload("res://ui/game_theme.gd")
const LandingCover = preload("res://game/landing_cover.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const Playfix = preload("res://tests/test_playfix_1222.gd")      # _main_at, _sort, _drop

static func _tap(m, k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		m._input(e)
		if down:
			m._unhandled_input(e)

## Row 9: the clock card grows after the goods bar was laid out (main refreshes the bar first): the bar moves at once.
## Red without _bar_follow() in ui/survival_hud.gd _fit_card.
func scene_test_goods_bar_follows_a_wider_clock_card(t) -> void:
	var pf = Playfix.new()
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in Playfix.SIZES:
		var m = pf._main_at(t, vp)
		m.hud_survival.refresh(m.sim)
		for i in 2:
			Playfix._sort(m.hud_survival.root)
			Playfix._sort(m.hud_colony.root)
			m.hud_colony.refresh(m.sim, -1)
		var was: float = m.hud_survival.card_rect().size.x
		t.check(m.hud_colony.top_rect().size.x > 0.0, "%s: the goods bar shows" % vp)
		t.check(not m.hud_survival.card_rect().intersects(m.hud_colony.top_rect()), "%s: the bar starts clear of the card" % vp)
		m.hud_survival.show_coords(true)
		m.hud_survival.set_coords("A line that makes the clock card a lot wider")
		var card: Rect2 = m.hud_survival.card_rect()
		t.check(card.size.x > was, "%s: the card grew (%d to %d)" % [vp, was, card.size.x])
		t.check(not card.intersects(m.hud_colony.top_rect()), "%s: the card %s lies over the goods bar %s" % [vp, card, m.hud_colony.top_rect()])
		pf._drop(m, keep)

## Rows 10 and 14: a building site's words stay off the Sleep card and off a waypoint's marker where it is drawn (a
## pinned one stands at the screen's edge). Red without the `sl` part of _tag_keep_outs / the mark_rects() line.
func scene_test_site_words_keep_off_the_sleep_card_and_markers(t) -> void:
	var pf = Playfix.new()
	var keep: int = GameTheme.ui_scale
	var m = pf._main_at(t, Vector2i(1280, 720))
	var cv = m.selection.cit_view
	m.sleep.sleeping = false
	m.sleep.offer_visible = true
	m.sleep._sync()
	var offer: Rect2 = m.sleep._offer.get_global_rect()
	t.check(offer.size.x > 0.0 and offer.size.y > 0.0, "the Sleep card shows")
	t.check(cv._tag_keep_outs().has(offer), "site words keep off the Sleep card %s" % offer)
	m.sleep.offer_visible = false
	m.sleep._sync()
	t.check(not cv._tag_keep_outs().has(offer), "no Sleep card, no empty place kept")
	var wm = m.wp_markers
	wm.set_process(false)
	wm.canvas.visible = true
	wm._ex(m.sim).waypoints.append({"id": 4321, "name": "Home", "color": 0, "x": m.sim.colony.home.x, "y": m.sim.colony.home.y,
		"hidden": false, "auto": ""})
	var drawn := Rect2(600, 10, 40, 48)
	wm._marks.assign([drawn])
	t.check(cv._tag_wp_boxes(Vector2(1280, 720)).has(drawn), "site words keep off the marker where it is drawn")
	var sig = cv._keep_now()
	wm._marks.assign([Rect2(700, 10, 40, 48)])
	t.check(cv._keep_now() != sig, "a marker that moves places the words again")
	pf._drop(m, keep)

## A card told at 1024x768 with the goal cards and the map open stands between them. Red without _notice_between in
## ui/hud.gd: the fire and robbery cards never came up there.
func scene_test_card_fits_between_the_goals_and_the_map(t) -> void:
	var pf = Playfix.new()
	var keep: int = GameTheme.ui_scale
	var side := 0
	for vp: Vector2i in [Vector2i(1920, 1080), Vector2i(1280, 720), Vector2i(1024, 768)]:
		var m = pf._main_at(t, vp)
		m.hud_survival.close_help()
		m.get_node("Alerts").poll()
		var goals = m.get_node("GoalCards")
		m.minimap.visible = true
		m.minimap._layout()
		for i in 3:
			Playfix._sort(m.hud_survival.root)
			Playfix._sort(m.hud_colony.root)
			Playfix._sort(goals.root)
			goals.refresh()
		t.check(goals.shown in ["strip", "panel"] and goals.placed.has_area(), "%s: the goal cards are up (%s)" % [vp, goals.shown])
		for words: Array in [["The shelter is on fire!", "Soldiers and people near it put it out. A well close by helps."],
				["Bandits robbed your stores!", "They took 40 goods. Soldiers near home can stop the next raid."]]:
			m.hud.notice(words[0], words[1])
			for i in 3:
				m.hud._place_notice()
			var r: Rect2 = m.hud.notice_box.get_global_rect()
			t.check(m.hud.notice_box.visible, "%s: '%s' is on the screen" % [vp, words[0]])
			t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(r), "%s: the whole card is on the screen: %s" % [vp, r])
			t.check(not r.intersects(goals.placed), "%s: the card %s keeps off the goals %s" % [vp, r, goals.placed])
			t.check(not r.intersects(m.hud_survival.card_rect()), "%s: the card %s keeps off the clock" % [vp, r])
			for q: Rect2 in m.hud.map_panel_rects():
				t.check(not r.intersects(q), "%s: the card %s keeps off the map %s" % [vp, r, q])
			t.check(m.hud._notice_line.text.replace("\n", " ") == words[1], "%s: every word is there: %s" % [vp, m.hud._notice_line.text])
			side += int(r.position.y < goals.placed.end.y)
			print("FIRSTHOUR card %s: %s, goals %s, map %s, bars %s" % [vp, r, goals.placed, m.hud.map_panel_rects(), m.hud._bars()])
			# No room under the goals at all: a column down to the bottom bar that the centred card would meet.
			var was: Rect2 = goals.placed
			var bars: Vector3 = m.hud._bars()
			var top: float = maxf(bars.x, 0.0)
			var low: float = minf(bars.y, bars.z if bars.z >= 0.0 else float(vp.y))
			goals.placed = Rect2(was.position.x, top, (vp.x - r.size.x) * 0.5 + 8.0 * GameTheme.ui_scale - was.position.x, low - top)
			m.hud.notice(words[0], words[1])
			for i in 3:
				m.hud._place_notice()
			r = m.hud.notice_box.get_global_rect()
			t.check(m.hud.notice_box.visible, "%s: no room under the goals, and '%s' is still on the screen" % [vp, words[0]])
			t.check(r.position.x >= goals.placed.end.x and r.end.x <= vp.x and r.end.y <= low, "%s: it stands beside them: %s, goals %s" % [vp, r, goals.placed])
			for q: Rect2 in m.hud.map_panel_rects():
				t.check(not r.intersects(q), "%s: and still off the map: %s, %s" % [vp, r, q])
			t.check(m.hud._notice_line.text.replace("\n", " ") == words[1], "%s: with every word: %s" % [vp, m.hud._notice_line.text])
			goals.placed = was
		pf._drop(m, keep)
	t.check(side > 0, "one card stood beside the goals")

## Row 11: More options on the Create page never starts with half a row (lane edge-032: the row its bottom edge cuts shows
## partly, so the cut is made at the top). Red without WholeRows.watch(mo) in ui/title_menu.gd.
func scene_test_more_options_shows_whole_rows(t) -> void:
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var m = TitleMenu.new()
	m.store = WorldStore.new(t.tmp_dir + "first_hour_title/")
	var p = UiPrefs.new()
	p.path = t.tmp_dir + "first_hour_prefs.cfg"
	m.prefs = p
	m.version_text = "test build"
	sv.add_child(m)
	m.open()
	m.show_page("create")
	m.find_child("MoreOptions", true, false).button_pressed = true
	t.check(m.more_options_shown(), "the button opens More options")
	for i in 3:
		Playfix._sort(m)
	WholeRows.flush()
	var sc: ScrollContainer = m._more_scroll
	var row: Control = null
	for ch in m._more_list.get_children():
		if ch is Control and ch.visible and ch.modulate.a > 0.0 and ch.size.y > 0.0 and ch.position.y >= ch.size.y * 1.5:
			row = ch
			break
	t.check(row != null, "a row to cut")
	if row != null:
		sc.custom_minimum_size.y = 0.0
		sc.size.y = row.size.y * 2.5
		sc.notification(Container.NOTIFICATION_SORT_CHILDREN)
		sc.scroll_vertical = int(row.position.y + row.size.y * 0.5)
		t.check(not WholeRows.ok(m._more_list), "the edge cuts a row before the frame is drawn")
		WholeRows.flush()
		t.check(WholeRows.ok(m._more_list), "half a row shows at the top of More options")
	sv.remove_child(m)
	m.free()
	sv.queue_free()

## Row 12: the loading cover says what goes on, whole at every size. Red without `bg.add_child(note(sz))` in
## game/landing_cover.gd _ready.
func scene_test_loading_cover_says_what_goes_on(t) -> void:
	for sz: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1024, 600), Vector2(393, 852), Vector2(320, 568)]:
		var box := Control.new()
		box.size = sz
		t.root.add_child(box)
		var l: Label = LandingCover.note(sz)
		box.add_child(l)
		var s: int = GameTheme.scale_for(sz)
		var font: Font = l.get_theme_font("font")
		var fs: int = l.get_theme_font_size("font_size")
		var r := l.get_global_rect()
		var need := font.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fs)
		t.check(l.text == LandingCover.NOTE_TEXT, "%s: the note's words" % sz)
		t.check(need.x <= r.size.x and need.y <= 24.0 * s, "%s: the words need %s in %s" % [sz, need, r.size])
		t.check(r.position.y >= sz.y * 0.5 + (LandingCover.BAR_DROP + LandingCover.BAR.y) * s, "%s: under the bar" % sz)
		t.check(r.end.y <= sz.y and r.position.x >= 0.0 and r.end.x <= sz.x, "%s: on the screen (%s)" % [sz, r])
		box.queue_free()
	var view := Node2D.new()
	t.root.add_child(view)
	var cover = LandingCover.new(view)
	t.root.add_child(cover)
	t.check(cover.bg.get_node_or_null("Note") != null, "the real cover has the note")
	cover.queue_free()
	view.queue_free()

## Row 13: hovering the clock tells when the day number goes up. Red without the two clock_label lines in
## ui/survival_hud.gd _ready.
func scene_test_clock_tells_when_a_day_starts(t) -> void:
	var pf = Playfix.new()
	var keep: int = GameTheme.ui_scale
	var m = pf._main_at(t, Vector2i(1280, 720))
	var l: Label = m.hud_survival.clock_label
	t.check(l.tooltip_text.contains("06:00") and l.mouse_filter == Control.MOUSE_FILTER_PASS, "the clock's hover words: %s" % l.tooltip_text)
	t.check(m.hud_survival.clock_text(2, 0) == "Day 2  06:00", "and they are true: %s" % m.hud_survival.clock_text(2, 0))
	pf._drop(m, keep)

## Row 15: the picker's note says how to get to Build mode, and the real keys do just that. Red with the old words
## ("Build mode (key 1)") in ui/inventory.gd MORE_NOTE and MORE_NOTE_CIT.
func scene_test_picker_note_is_what_the_keys_do(t) -> void:
	var pf = Playfix.new()
	var keep: int = GameTheme.ui_scale
	var m = pf._main_at(t, Vector2i(1280, 720))
	m.hud_survival.close_help()
	_tap(m, KEY_E)
	t.check(m.inventory.is_open(), "E opens the picker")
	t.check(m.inventory.more_note.text.contains("press 1 twice"), "the note: %s" % m.inventory.more_note.text)
	for words: String in [m.inventory.MORE_NOTE, m.inventory.MORE_NOTE_CIT]:
		t.check(words.contains("press 1 twice"), "both notes say it: %s" % words)
	_tap(m, KEY_1)
	t.check(not m.inventory.is_open() and not m.build_mode.is_active(), "the first 1 only closes the picker")
	_tap(m, KEY_1)
	t.check(m.build_mode.is_active(), "the second 1 opens Build mode")
	pf._drop(m, keep)
