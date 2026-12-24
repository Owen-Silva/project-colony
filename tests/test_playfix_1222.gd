extends RefCounted
## Lane playfix-1222 (play test 2026-12-22, research/qa-1222-play.md): what a new friend trips over.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const SEED := 424242
const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]

# --- helpers (as in test_play_fix.gd) ---

func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "playfix_1222_saves/"
	m.worlds_dir = t.tmp_dir + "playfix_1222_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.set_hand("")
	return m

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

func _drop(m, keep: int) -> void:
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func _goals(m):
	var g = load("res://ui/goal_cards.gd").attach(m)
	g.auto_refresh = false
	for sc in g.root.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.hud_survival.close_help()
	return g

# --- 1: the breath bar is never under the goal cards ---

func scene_test_breath_bar_is_not_covered(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var g = _goals(m)
		m.recent = ["crate"]
		m._sync_hand()
		for i in 3:
			_sort(m.hud_colony.root)
			_sort(m.hud_survival.root)
		m.menu_bar.place_recent()
		g.refresh()
		_sort(g.root)
		g.refresh()
		t.check(g.shown != "" and g.placed.has_area(), "%s: the goal cards show (%s)" % [vp, g.shown])
		var before: int = m.hud_colony.bottom_rects().size()
		m.sim.hero_air = Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS / 2
		m.hud_survival._update_breath(m.sim)
		t.check(m.hud_survival.breath_bar.is_visible_in_tree(), "%s: short of breath: the bar shows" % vp)
		var b: Rect2 = m.hud_survival.breath_bar.get_global_rect()
		t.check(b.has_area() and Rect2(Vector2.ZERO, Vector2(vp)).encloses(b), "%s: the breath bar is on screen: %s" % [vp, b])
		t.check(m.hud_colony.bottom_rects().size() == before + 1, "%s: the bottom row counts the breath bar" % vp)
		g.refresh()
		_sort(g.root)
		g.refresh()
		t.check(not g.placed.intersects(b), "%s: the goals %s (%s) keep off the breath bar %s" % [vp, g.placed, g.shown, b])
		for other: Control in [m.menu_bar.recent_box, m.hud_colony._hotbar_col, m.hud_survival.hp_bar]:
			t.check(not other.is_visible_in_tree() or not other.get_global_rect().intersects(b),
				"%s: %s %s keeps off the breath bar %s" % [vp, other.name, other.get_global_rect(), b])
		t.check(not m.hud_colony.menu_bar_rect().intersects(b), "%s: the menu bar keeps off it" % vp)
		m.sim.hero_air = 0
		m.hud_survival._update_breath(m.sim)
		t.check(m.hud_colony.bottom_rects().size() == before, "%s: breath back: the room is free again" % vp)
		_drop(m, keep)

# --- 2: no knock-out loop ---

func _sim(diff: int):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	return s

## Dark open ground ~20 tiles from home. (-1, -1) if none.
func _dark(s) -> Vector2i:
	var h: Vector2i = s.colony.home
	for r in [20, 24, 16, 28]:
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q: Vector2i = s.find_landing(posmod(h.x + d.x * r, Defs.WORLD_W), h.y + d.y * r)
			if q.x >= 0 and not s.creatures.lit(q) and Defs.tile_dist(q, h) >= 12:
				return q
	return Vector2i(-1, -1)

## Hard, night, the hero just back on his feet at q (as _respawn leaves him) with two stalkers right beside him.
func _just_back(t, s) -> Array:
	var q := _dark(s)
	t.check(q.x >= 0, "no dark open spot near home")
	if q.x < 0:
		return []
	s.day_time = Defs.NIGHT_START
	s._respawn()
	s.hero_x = q.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = q.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.creatures.list.clear()
	var out: Array = []
	for o in [Vector2i(1, 0), Vector2i(0, 1)]:
		var c: Dictionary = s.creatures.spawn(Defs.Creature.STALKER, q + o)
		c.cd = 0
		out.append(c)
	return out

func test_stalkers_leave_him_alone_after_a_knock_out(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	var cs := _just_back(t, s)
	if cs.is_empty():
		return
	var far := 0
	for i in 30 * 30 - 1:
		s.step()
		if i == 30 * 20:
			for c in cs:
				far = maxi(far, Defs.tile_dist(s.creatures.tile_of(c), s.hero_tile()))
		if s.hero_down > 0 or s.hero_hp < Defs.HERO_HP - 60:
			break
	t.check(s.hero_down == 0 and s.hero_guard > 0, "no knock-out in the first 30 s (down %d, guard %d)" % [s.hero_down, s.hero_guard])
	t.check(far >= 8, "the stalkers walked off (%d tiles after 20 s)" % far)
	for c in cs:
		t.check(int(c.tg) == -1, "nobody hunts him in the calm (target %d)" % int(c.tg))

func test_damage_still_counts_after_six_seconds(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	s._respawn()
	var hp: int = s.hero_hp
	s.hurt_hero(5, "a test")
	t.check(s.hero_hp == hp, "safe at once after a respawn")
	s.hero_guard -= Defs.HERO_RESPAWN_GUARD
	s.hurt_hero(5, "a test")
	t.check(s.hero_hp == hp - 5, "after 6 s other damage counts again (hp %d)" % s.hero_hp)

func test_hitting_a_stalker_ends_the_calm(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	var cs := _just_back(t, s)
	if cs.is_empty():
		return
	s.creatures.hit(s, cs[0], 1)
	t.check(s.hero_guard == 0, "he hit one: the calm is over (guard %d)" % s.hero_guard)

func test_the_walk_draws_no_random_number(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	var cs := _just_back(t, s)
	if cs.is_empty():
		return
	s.creatures.refresh(s)
	s.creatures._scan_players(s)
	var before: Array = [s.rng.state]
	for c in cs:
		t.check(s.creatures._walk_off(s, c, s.hero_tile(), Vector2i(s.hero_x, s.hero_y)), "the stalker walks off")
	var after: Array = [s.rng.state]
	t.check(before == after, "no random number was drawn")

## Two players: the friend's hero just came back; the stalker beside him leaves, and still bites once the calm is over.
func test_calm_for_a_friend_too(t) -> void:
	var Mp = load("res://tests/test_mp_creatures.gd")
	var r: Array = Mp._setup(t)
	if r.is_empty():
		return
	var s = r[0]
	var p = r[1]
	p.hero.guard = Defs.HERO_RESPAWN_CALM - Defs.HERO_RESPAWN_GUARD
	var c: Dictionary = Mp._stalker_at(s, r[2])
	c.cd = 0
	var hp: int = p.hero.hp
	s.creatures._tick_stalker(s, c, true)
	t.check(p.hero.hp == hp and int(c.tg) == -1, "in the calm it does not bite (hp %d -> %d, target %d)" % [hp, p.hero.hp, int(c.tg)])
	p.hero.guard = 0
	c.x = p.hero.x
	c.y = p.hero.y
	c.stun = 0
	s.creatures._retarget(s, c)
	s.creatures._tick_stalker(s, c, true)
	t.check(p.hero.hp < hp, "after it, it bites again (hp %d -> %d)" % [hp, p.hero.hp])

## Soldiers: no damage in the 3rd second after a respawn, damage in the 10th, for the acting player's hero and a friend's.
func test_soldiers_hurt_him_after_six_seconds(t) -> void:
	var r: Array = load("res://tests/test_mp_creatures.gd")._setup(t)
	if r.is_empty():
		return
	var s = r[0]
	s.army.sim = s   # bound only inside a tick
	for pid in 2:
		var h = s.players[pid].hero
		var mine: bool = pid == s.acting
		for sec: int in [3, 10]:
			var guard: int = Defs.HERO_RESPAWN_CALM - sec * 30
			if mine:
				s.hero_guard = guard
			else:
				h.guard = guard
			var hp: int = s.hero_hp if mine else h.hp
			s.army._hurt_hero(pid, 5, "a test")
			var lost: int = hp - (s.hero_hp if mine else h.hp)
			t.check(lost == (0 if sec == 3 else 5), "player %d (acting %s), second %d: lost %d" % [pid, mine, sec, lost])
	s.army.sim = null

# --- 3: a friend's offer is told ---

static func _desks(t) -> Array:
	var D = load("res://tests/test_diplo_screen.gd")
	var r: Array = D._setup(t, 771)
	if r.is_empty():
		return []
	load("res://tests/test_letters.gd")._war(r[0], Defs.Difficulty.HARD)
	for c in [r[1], r[2]]:
		c.tick()
	return [D, r[0], r[1], r[2], r]

static func _pact(s, from: int, to: int, op: String, kind: String) -> void:
	var c: Dictionary = Commands.pact(int(s.tick), to, op, kind)
	c["by"] = from
	s.enqueue_net(c)
	s.apply_due()

func scene_test_a_friends_offer_is_told(t) -> void:
	var w := _desks(t)
	if w.is_empty():
		return
	var D = w[0]
	var s = w[1]
	var a = w[2]
	var b = w[3]
	var adv := func():
		load("res://tests/test_deals.gd")._adv(s, s.tick + 60)
		a.tick()
		b.tick()
	var base: int = b.ui.button.unread
	_pact(s, 0, 1, "offer", "ally")
	adv.call()
	t.check(b.ui.last_toast == "Owen offers you an alliance (L to read)", "Sam reads: '%s'" % b.ui.last_toast)
	t.check(b.ui.button.unread == base + 1, "the badge counts it (%d, was %d)" % [b.ui.button.unread, base])
	t.check(a.ui.last_toast == "", "Owen did it himself: no toast ('%s')" % a.ui.last_toast)
	b.ui.open_deals(-1)
	b.tick()
	t.check(b.desk.pid == 0 and b.ui.button.unread == base, "seen: the badge drops it (%d)" % b.ui.button.unread)
	b.desk.close()
	_pact(s, 1, 0, "accept", "ally")
	adv.call()
	t.check(a.ui.last_toast == "Sam said yes. You are allies now (L to read)", "Owen reads: '%s'" % a.ui.last_toast)
	t.check(a.ui.button.unread == 1 and b.ui.button.unread == base, "only Owen's badge counts it")
	_pact(s, 1, 0, "break", "ally")
	adv.call()
	t.check(a.ui.last_toast == "Sam broke the alliance. It ends in 1 day (L to read)", "Owen reads: '%s'" % a.ui.last_toast)
	t.check(a.ui.button.unread == 2, "two things to read (%d)" % a.ui.button.unread)
	a.ui.open_deals(-1)
	a.tick()
	t.check(a.ui.button.unread == 0, "seen (%d)" % a.ui.button.unread)
	D._end(w[4])

# --- 4. "(all working)" while they sleep ---

class Family extends RefCounted:
	func can_work(p: Dictionary) -> bool:
		return int(p.get("age", 0)) == 0

class Town extends RefCounted:
	var cit_host = RefCounted.new()
	var families := Family.new()
	var orders = null
	var agents: Array = []
	var storm_now := false
	func population() -> int:
		return agents.size()

static func _folk(n: int, more: Dictionary) -> Array:
	var out: Array = []
	for i in n:
		var p := {"id": 1, "b": 7, "gov": 0, "job": 1, "task": {}}
		p.merge(more.duplicate(true), true)
		out.append(p)
	return out

func test_people_line_says_who_sleeps_and_who_is_a_child(t) -> void:
	var H = load("res://ui/colony_hud.gd")
	var c := Town.new()
	var bed := {"task": {"k": "shelter"}}
	c.agents = _folk(6, bed) + _folk(4, {"age": 1}) + _folk(10, {})
	var line: String = H.colonists_text(c, H.idle_parts(c))
	t.check(line == "People 20 (6 asleep, 4 children)", "night: '%s'" % line)
	c.agents = _folk(3, {}) + _folk(1, {"age": 1, "task": {"k": "shelter"}})
	line = H.colonists_text(c, H.idle_parts(c))
	t.check(line == "People 4 (1 child)", "a sleeping child counts once: '%s'" % line)
	c.agents = _folk(3, {})
	line = H.colonists_text(c, H.idle_parts(c))
	t.check(line == "People 3 (all working)", "nobody left out: '%s'" % line)
	c.agents = _folk(2, bed) + _folk(1, {"down": 1, "task": {"k": "shelter"}})
	c.storm_now = true
	line = H.colonists_text(c, H.idle_parts(c))
	t.check(line == "People 3 (2 in shelter, 1 hurt)", "a storm by day: '%s'" % line)
	c.storm_now = false
	c.agents = _folk(3, {}) + _folk(2, {"age": 1}) + _folk(1, {"age": 1, "down": 1})
	line = H.colonists_text(c, H.idle_parts(c))
	t.check(line == "People 6 (1 hurt, 2 children)", "a hurt child is hurt, as the red line counts it: '%s'" % line)
	c.agents = _folk(12, bed) + _folk(14, {"age": 1}) + _folk(11, {"b": 0, "job": 0}) + _folk(12, {"b": 0, "gov": 1})
	line = H.colonists_text(c, H.idle_parts(c))
	t.check(line == "People 49 (12 unassigned, 11 resting, 12 asleep,\n14 children)", "too wide: two lines: '%s'" % line)

# --- 5. The health bar's words and the hurt line ---

func test_hurt_colonists_in_words(t) -> void:
	var S = load("res://ui/survival_hud.gd")
	t.check(S.hurt_text(1) == "1 colonist is hurt", S.hurt_text(1))
	t.check(S.hurt_text(3) == "3 colonists are hurt", S.hurt_text(3))

func scene_test_health_words_keep_off_the_heart(t) -> void:
	for sz in SIZES:
		var keep: int = GameTheme.ui_scale
		var main = _main_at(t, sz)
		var hs = main.hud_survival
		_sort(hs.root)
		main.sim.hero_hp = Defs.HERO_HP
		for cold in [0, 90]:
			main.sim.hero_cold = cold
			hs.refresh(main.sim)
			_sort(hs.root)
			var l: Label = hs.hp_label
			t.check(l.text == ("Cold! Health %d" % Defs.HERO_HP if cold > 0 else "Health %d/%d" % [Defs.HERO_HP, Defs.HERO_HP]), "%s: '%s'" % [sz, l.text])
			var f := l.get_theme_font(&"font")
			var w := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
			var box := l.get_global_rect()
			var left := box.get_center().x - w * 0.5
			var heart: float = hs.hp_bar.get_global_rect().position.x + 18.0 * GameTheme.ui_scale
			t.check(left >= heart, "%s cold %d: the words start at %.0f, the heart ends at %.0f" % [sz, cold, left, heart])
			t.check(left + w <= hs.hp_bar.get_global_rect().end.x, "%s cold %d: and end inside the bar" % [sz, cold])
		_drop(main, keep)

# --- 6. After the peace the list row says so ---

func scene_test_list_row_says_at_peace(t) -> void:
	var CD = load("res://tests/test_civ_desk.gd")
	var TC = load("res://tests/test_civ_diplo.gd")
	var Diplo = load("res://sim/civs/diplo.gd")
	var s = TC._world()
	var c = CD._solo(t, s)
	var cid: int = TC._easy(s)
	CD._calm(s, c, cid, -80)
	c.desk.show_civ()
	c.tick()
	t.check(c.text("Standing", CD._row(c, cid)) == "Hostile", "before: '%s'" % c.text("Standing", CD._row(c, cid)))
	var d: Dictionary = TC._signed(s, cid, [{"k": "peace"}], 10, 0)
	t.check(String(d.state) == "signed", "peace is signed (test setup: %s %s)" % [d.state, d.why])
	CD._calm(s, c, cid, -80)
	t.check(Diplo.standing_word(Diplo.standing_of(s, cid, 0)) == "hostile", "they still dislike him (test setup)")
	c.tick()
	var row = CD._row(c, cid)
	t.check(c.text("Line", row) == "At peace, 10 days left", "the row: '%s'" % c.text("Line", row))
	t.check(c.text("Standing", row) == "", "and no 'Hostile' beside it: '%s'" % c.text("Standing", row))
	s.tick += 4 * Defs.DAY_TICKS
	c.tick()
	t.check(c.text("Line", CD._row(c, cid)) == "At peace, 6 days left", "it counts down: '%s'" % c.text("Line", CD._row(c, cid)))
	c.host.queue_free()

# --- 8. What works stands above the "Locked" line ---

func scene_test_working_rules_stand_above_the_locked_line(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	var sm: Dictionary = load("res://tests/test_s3view_ui.gd").new()._building(s, "smelter", s.hero_tile().x + 6, s.hero_tile().y + 6)
	s.colony.tech.unlock("work_orders")
	var ap = load("res://ui/automation_panel.gd").new()
	t.root.add_child(ap)
	ap.show_building(s, sm.id)
	t.check(ap.lock_summary.visible and ap.lock_summary.text == "Locked: research Logistics for more rules", "the line: '%s'" % ap.lock_summary.text)
	for rule in ["target", "prio"]:
		t.check(ap.rows[rule].visible, "%s works" % rule)
		t.check(ap.rows[rule].get_index() < ap.lock_summary.get_index(), "%s stands above the Locked line" % rule)
	t.check(ap.lock_summary.get_index() == ap.get_child_count() - 1, "the Locked line comes last")
	ap.queue_free()

# --- Goal cards fold by themselves after day 2, once per world ---

class FirstCards extends "res://ui/goal_cards.gd":
	func _first_rows(_c) -> Array:
		return [["Set a tax rate: Government (G), Taxes & levers", false], ["Hire a works crew: Government (G), Works crew", false]]

func _fold_main(t, vp: Vector2i, world: String):
	var m = _main_at(t, vp)
	var p = load("res://ui/ui_prefs.gd").new()
	p.path = t.tmp_dir + "playfix_1222_prefs.cfg"
	p.load_cfg()
	m.prefs = p
	m.world_id = world
	m.hud_survival.close_help()
	return m

static func _again(g) -> void:
	for i in 2:
		g.refresh()
		_sort(g.root)

func scene_test_goal_cards_fold_after_day_two(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var w := "fold_%d" % vp.x
		var m = _fold_main(t, vp, w)
		var g = _goals(m)
		for day in [1, 2]:
			m.sim.day = day
			_again(g)
			t.check(g.shown == "strip", "%s day %d: the cards show (%s)" % [vp, day, g.shown])
		m.sim.day = 3
		_again(g)
		t.check(g.shown == "wait" and g.wait_btn.is_visible_in_tree() and not g.col.visible, "%s day 3: folded to the Goals button (%s)" % [vp, g.shown])
		var st: Array = m.sim.players[0].goals.first_open(m.sim.colony, String(g.offered[0]))
		t.check(g.wait_btn.text == "Next: " + load("res://sim/goals.gd").step_short(st) and g.wait_btn.text.length() > 8, "%s: the button names the next step (%s)" % [vp, g.wait_btn.text])
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(g.wait_btn.get_global_rect()), "%s: it is on screen (%s)" % [vp, g.wait_btn.get_global_rect()])
		m.sim.day = 5
		_again(g)
		t.check(g.shown == "wait", "%s day 5: still folded (%s)" % [vp, g.shown])
		g.wait_btn.pressed.emit()
		_again(g)
		t.check(g.shown == "strip" and g.offered.size() == 3, "%s: pressing Goals opens the cards (%s)" % [vp, g.shown])
		m.sim.day = 9
		_again(g)
		t.check(g.shown == "strip", "%s: opened once, they never fold by themselves again (%s)" % [vp, g.shown])
		_drop(m, keep)
		m = _fold_main(t, vp, w)
		g = _goals(m)
		m.sim.day = 9
		_again(g)
		t.check(g.shown == "strip", "%s: also after the world is loaded again (%s)" % [vp, g.shown])
		m.world_id = w + "_other"
		_again(g)
		t.check(g.shown == "wait", "%s: another world folds its own cards (%s)" % [vp, g.shown])
		_drop(m, keep)

## With "Your first steps" up, that card stays and the Goals button stands under it.
func scene_test_folded_goals_under_the_first_steps(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _fold_main(t, vp, "first_%d" % vp.x)
		var g := FirstCards.new()
		g.main = m
		g.auto_refresh = false
		m.add_child(g)
		for sc in g.root.find_children("ThemeScaler", "", true, false):
			sc._check()
		m.sim.day = 3
		_again(g)
		var b = g.col.find_child("GoalsUnder", true, false)
		t.check(g.shown == "first" and b != null and b.is_visible_in_tree(), "%s: first steps with the Goals button (%s)" % [vp, g.shown])
		t.check(b != null and b.text.begins_with("Next: "), "%s: it names the next step (%s)" % [vp, b.text if b != null else ""])
		if b != null:
			t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(b.get_global_rect()), "%s: the button is on screen: %s" % [vp, b.get_global_rect()])
			b.pressed.emit()
			var opened: String = g.shown
			t.check(opened in ["strip", "panel"] and g.offered.size() == 3, "%s: pressing it shows the cards (%s)" % [vp, opened])
		_drop(m, keep)
