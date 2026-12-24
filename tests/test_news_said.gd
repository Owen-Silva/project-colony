extends RefCounted
## Lane news-said: no important message is lost. Short messages wait their turn in the HUD, and a war is a card.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Hud = preload("res://ui/hud.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const NavyPanel = preload("res://ui/navy_panel.gd")

# --- helpers ---

func _main_at(t, vp := Vector2i(1280, 720)):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "news_said_saves/"
	m.worlds_dir = t.tmp_dir + "news_said_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m._update_hud()
	_quiet(m)
	return m

func _drop(m, keep: int) -> void:
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

static func _quiet(m) -> void:
	m.hud.clear_news()
	m.hud._toast_until = 0
	m.sim.events.clear()
	m.sim.event_to.clear()

## `ms` go by for the messages (no waiting in a test).
static func _pass(h, ms: int) -> void:
	h._toast_from -= ms
	h._toast_until -= ms
	for w in h._say:
		w[4] -= ms

## Every message in the order it comes up, with the ms it was up: [[text, ms], ...]. Frames of 50 ms.
static func _watch(m, ms: int) -> Array:
	var out: Array = []
	for i in ms / 50:
		m._update_hud()
		var now: String = m.hud.toast_text()
		if now != "":
			if out.is_empty() or out[-1][0] != now:
				out.append([now, 0])
			out[-1][1] += 50
		_pass(m.hud, 50)
	return out

static func _texts(seen: Array) -> Array:
	return seen.map(func(e): return e[0])

# --- 1: messages wait their turn ---

## Red without _say_events (the newest only) in game/main.gd.
func scene_test_news_batch_of_four_is_all_seen(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	var said := ["Pithal declared war on you.", "Berries are ripe.", "A trader came by.", "The offer from Pithal ran out."]
	for e: String in said:
		m.sim.event(e)
	var seen := _watch(m, 9000)
	t.check(_texts(seen) == said, "all four, in order: %s" % [seen])
	for i in seen.size():
		t.check(seen[i][1] >= 1000, "'%s' stays long enough to read: %d ms" % seen[i])
	var before := 0
	for i in seen.size() - 1:
		before += int(seen[i][1])
	t.check(before <= 4100, "the newest is up within 4 s: %d ms" % before)
	_drop(m, keep)

## Red without the collapse in ui/hud.gd news().
func scene_test_news_same_words_are_one_message(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	for e in ["A", "B", "A", "B", "B"]:
		m.sim.event(e)
	t.check(_texts(_watch(m, 8000)) == ["A", "B"], "each once")
	for e in ["A", "B", "C", "B", "C"]:      # not side by side: _watch cannot tell a repeat of the one before it
		m.sim.event(e)
	var seen := _texts(_watch(m, 12000))
	t.check(seen == ["A", "B", "C"], "nothing comes round again: %s" % [seen])
	_drop(m, keep)

## Red without the SAY_MAX loop in ui/hud.gd news().
func scene_test_news_crowd_drops_the_oldest_unimportant(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	var h = m.hud
	h.news("first")
	h.news("a civ speaks", [], 2500, true)
	for i in 7:
		h.news("small %d" % i)
	t.check(h.news_waiting() == ["a civ speaks", "small 3", "small 4", "small 5", "small 6"], "five wait: %s" % [h.news_waiting()])
	var seen := _watch(m, 12000)
	t.check(_texts(seen) == ["first", "a civ speaks", "small 3", "small 4", "small 5", "small 6"], "seen: %s" % [seen])
	var before := 0
	for i in seen.size() - 1:
		before += int(seen[i][1])
	t.check(before <= 4200, "the newest of a crowd is still up within about 4 s: %d ms" % before)
	_drop(m, keep)

## Red without the ANSWERS test in game/main.gd _say_events and without the push_front in ui/hud.gd toast().
func scene_test_news_a_refusal_shows_at_once(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	m.sim.event("news one")
	m.sim.event("news two")
	m._update_hud()
	t.check(m.hud.toast_text() == "news one", "up: '%s'" % m.hud.toast_text())
	_pass(m.hud, 300)
	m.sim.event("Can't build here: too steep")
	m._update_hud()
	t.check(m.hud.toast_text() == "Can't build here: too steep", "the answer is up at once: '%s'" % m.hud.toast_text())
	var seen := _watch(m, 9000)
	t.check(_texts(seen) == ["Can't build here: too steep", "news one", "news two"], "and the news it cut short comes back: %s" % [seen])
	m.hud.news("waiting a")
	m.hud.news("waiting b")
	m.hud.toast("Saved")
	t.check(m.hud.toast_text() == "Saved", "Saved is up at once")
	_drop(m, keep)

## Red without the _unsay in drop_toast and drop_waiting in navy_panel.drop_stale.
func scene_test_news_dropped_words_do_not_come_back(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	var h = m.hud
	h.news("one")
	h.news("two")
	h.news(NavyPanel.EVT + "old reason.")
	h.news(NavyPanel.EVT + "new reason.")
	h.drop_toast("two")
	t.check(h.toast_text() == "one" and not "two" in h.news_waiting(), "a waiting one is taken back: %s" % [h.news_waiting()])
	NavyPanel.drop_stale(m, NavyPanel.EVT + "new reason.")
	t.check(h.news_waiting() == [NavyPanel.EVT + "new reason."], "the outdated refusal goes, the true one stays: %s" % [h.news_waiting()])
	h.drop_toast("one")
	t.check(h.toast_text() == "", "the one on screen goes at once")
	m._update_hud()
	t.check(h.toast_text() == NavyPanel.EVT + "new reason.", "and the next has its turn: '%s'" % h.toast_text())
	_drop(m, keep)

## Red without clear_news in game/main.gd _update_hud.
func scene_test_news_of_the_last_world_is_over(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	m.hud.news("old one")
	m.hud.news("old two")
	var s = Sim.new()
	s.new_game(4242)
	m._attach(s, true)
	m._update_hud()
	t.check(not "old two" in m.hud.news_waiting(), "nothing of the old world waits: %s" % [m.hud.news_waiting()])
	_drop(m, keep)

## The "?" helper's history has every one of them, the dropped ones too.
func scene_test_news_history_has_them_all(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	for i in 14:
		m.sim.event("line %d" % i)
	m._update_hud()
	var all: Array = m.helper.events.items().map(func(e): return e[2])
	for i in 14:
		t.check("line %d" % i in all, "history has line %d" % i)
	t.check(m.hud.news_waiting().size() <= 5, "while at most five wait")
	_drop(m, keep)

# --- 2: a war is a card ---

const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Contract = preload("res://ui/contract.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TV = preload("res://tests/test_mp_view.gd")
const TVU = preload("res://tests/test_mp_view_ui.gd")
const DAY := Defs.DAY_TICKS

## The game on the world `s`, its alerts polled by hand and primed.
func _war_main(t, s, vp := Vector2i(1280, 720)):
	var m = _main_at(t, vp)
	m._attach(s, true)
	_by_hand(m)
	return m

static func _by_hand(m):
	var a = m.get_node("Alerts")
	a.auto_poll = false
	if a.timer != null:
		a.timer.stop()
	a.poll()
	m._update_hud()
	_no_cards(m)
	_quiet(m)
	return a

static func _no_cards(m) -> void:
	m.hud._cards.clear()
	m.hud._card = {}
	m.hud._notice_until = 1
	m._update_hud()

## The titles of the war cards: the one on screen, then the waiting ones.
static func _cards(m) -> Array:
	return ([m.hud._card.title] if not m.hud._card.is_empty() else []) + m.hud.cards_waiting()

static func _tick_card(h, ms: int) -> void:
	h._notice_from -= ms
	h._notice_until -= ms

static func _lay(c: Node) -> void:
	if c is Container:
		c.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for k in c.get_children():
		_lay(k)

## The card is up with this button (no card was ever made: no box either).
static func _go_up(m, text: String) -> bool:
	return m.hud.notice_box != null and m.hud.notice_box.visible and m.hud._notice_btn.visible and m.hud._notice_btn.text == text

## A real mouse click on the card's button.
static func _press_go(m) -> void:
	var box: Control = m.hud.notice_box
	box.size = box.get_combined_minimum_size()
	_lay(box)
	var at: Vector2 = m.hud._notice_btn.get_global_rect().get_center()
	var vp: Viewport = m.get_viewport()
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	vp.push_input(mv, true)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		vp.push_input(e, true)

## A real feud from the grudge to the march: one card each for the warning, the war and the army, although a small message
## comes in the same tick every time. Red without _new_war in game/alerts.gd poll().
func scene_test_news_war_each_step_is_one_card(t) -> void:
	var keep: int = GameTheme.ui_scale
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var m = _war_main(t, s)
	var a = m.get_node("Alerts")
	var nm: String = a._name(s, cid)
	TW._anger(s, cid)
	var got: Array = []
	var lines := {}
	var row: Array = s.diplo._row(s, cid, 0)
	for i in 400:
		TW._go(t, s, s.tick + 300, cid, CivWar.St.MARCH)
		s.event("The offer from %s ran out." % nm, 0)
		a.poll()
		m._update_hud()
		for c in _cards(m):
			got.append(c)
		if not m.hud._card.is_empty():
			t.check(m.hud.toast_text() != "", "the small message is up beside the card")
		for j in 4:                               # two in one step: each has its turn on the screen
			if m.hud._card.is_empty():
				break
			lines[m.hud._card.title] = m.hud._notice_raw
			_tick_card(m.hud, 4000)
			m._update_hud()
		_no_cards(m)
		_quiet(m)
		if TW._state(s, cid) == CivWar.St.MARCH:
			break
	t.check(int(row[Diplo.WAR]) == 1 and TW._state(s, cid) == CivWar.St.MARCH, "they marched: %s, state %d" % [row, TW._state(s, cid)])
	var want := ["%s warns you!" % nm, "%s declared war on you!" % nm, "%s's army is coming!" % nm]
	t.check(got == want, "one card each: %s" % [got])
	t.check(String(lines.get(want[0], "")).begins_with("Sign peace within "), "the warning: %s" % lines.get(want[0], ""))
	t.check(String(lines.get(want[2], "")).contains(" your town in "), "the arrival: %s" % lines.get(want[2], ""))
	for i in 5:
		a.poll()
	t.check(_cards(m).is_empty(), "and nothing twice: %s" % [_cards(m)])
	_drop(m, keep)

## Everything in one poll (high speed): all three come up one after the other, each long enough to read; a warning that
## has become a war is not shown. Red without the queue in ui/hud.gd card().
func scene_test_news_war_cards_wait_for_each_other(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	var h = m.hud
	var still := [true]
	h.card("one", "first")
	h.card("two", func(): return "second" if still[0] else "")
	h.card("three", "third")
	h.card("three", "third")
	m._update_hud()
	t.check(_cards(m) == ["one", "two", "three"], "in line, once each: %s" % [_cards(m)])
	_tick_card(h, 1000)
	m._update_hud()
	t.check(h._card.title == "one", "it can be read first")
	still[0] = false
	_tick_card(h, 4000)
	m._update_hud()
	t.check(_cards(m) == ["three"], "what is no longer true is skipped: %s" % [_cards(m)])
	h.notice("The house is on fire!", "Run.")
	t.check(h.notice_text.begins_with("The house is on fire!") and h.cards_waiting() == ["three"], "a fire cuts in, the card comes back: %s" % [h.cards_waiting()])
	_tick_card(h, 5000)
	m._update_hud()
	t.check(_cards(m) == ["three"] and h.notice_box.visible, "back on the screen")
	_drop(m, keep)

## Saved and loaded in the day of the warning: no second card; the war that follows has its own. Red without the war part
## of prime() in game/alerts.gd.
func scene_test_news_war_load_is_silent(t) -> void:
	var keep: int = GameTheme.ui_scale
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	s.diplo = Diplo.new()
	s.diplo.opened = 1
	var row: Array = s.diplo._row(s, cid, 0)
	var m = _war_main(t, s)
	row[Diplo.WARN] = s.tick
	m.get_node("Alerts").poll()
	t.check(_cards(m).size() == 1, "warned: %s" % [_cards(m)])
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads")
	m._attach(q, true)
	m._update_hud()
	t.check(_cards(m).is_empty(), "the old world's card is gone: %s" % [_cards(m)])
	var a = m.get_node("Alerts")
	for i in 3:
		a.poll()
	t.check(int(q.diplo._row(q, cid, 0)[Diplo.WARN]) > 0 and _cards(m).is_empty(), "loaded, still warned, no second card: %s" % [_cards(m)])
	q.diplo._row(q, cid, 0)[Diplo.WAR] = 1
	q.diplo._row(q, cid, 0)[Diplo.WARN] = 0
	a.poll()
	t.check(_cards(m) == ["%s declared war on you!" % a._name(q, cid)], "the war itself: %s" % [_cards(m)])
	_drop(m, keep)

## Peace, a peace they do not renew, a lost outpost; and no card for a war I declared or one that is not mine.
func scene_test_news_war_ends_and_losses(t) -> void:
	var keep: int = GameTheme.ui_scale
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	s.diplo = Diplo.new()
	s.diplo.opened = 1
	var row: Array = s.diplo._row(s, cid, 0)
	row[Diplo.WAR] = 1
	var m = _war_main(t, s)
	var a = m.get_node("Alerts")
	var nm: String = a._name(s, cid)
	var p: Dictionary = s.diplo._write(cid, 0, 0, "signed", s.tick, s.tick, [[Diplo.PEACE, 0, 0, -1]], 5, 0, "", {})
	row[Diplo.WAR] = 0
	s.diplo.truce[cid * 8] = s.tick + 2 * DAY
	a.poll()
	t.check(_cards(m) == ["The war with %s is over" % nm] and m.hud._notice_raw.begins_with("You signed peace."), "over: %s '%s'" % [_cards(m), m.hud._notice_raw])
	_no_cards(m)
	p.state = "ended"
	p.why = "grudge"
	a.poll()
	t.check(_cards(m) == ["%s ended your peace" % nm], "not renewed: %s" % [_cards(m)])
	_no_cards(m)
	t.check(s.colony.buildings.size() > 0, "a building")
	if s.civ_war.siege != null and s.colony.buildings.size() > 0:
		var key := int(s.colony.buildings[0].id) * 8
		s.civ_war.siege.posts[key] = [cid, 0, 30]
		a.poll()
		t.check(_cards(m).is_empty(), "not lost yet: %s" % [_cards(m)])
		s.civ_war.siege.posts[key] = [cid, 1, 0]
		a.poll()
		a.poll()
		t.check(_cards(m) == ["%s took your outpost!" % nm], "lost: %s" % [_cards(m)])
		_no_cards(m)
	else:
		t.check(false, "no siege part to test the outpost with")
	s.diplo.decl[cid * 8] = s.tick + DAY
	a.poll()
	s.diplo.decl.erase(cid * 8)
	row[Diplo.WAR] = 1
	a.poll()
	t.check(_cards(m).is_empty(), "a war I declared is no news to me: %s" % [_cards(m)])
	_drop(m, keep)

## Two players: the guest sees the war on him, not the host's; a civ he has not met keeps its name to itself; a broken
## pact is a card for the one it was broken with. Red without the `key % 8 != me` test in game/alerts.gd _feuds.
func scene_test_news_war_guest_sees_his_own(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = TV._mp_sim(2)
	var m = _main_at(t)
	var fake = TVU._fake_net("client", 1)      # (with players_info(), as every session has)
	m.net = fake
	m._net_attached(s, true)
	var a = _by_hand(m)
	t.check(m.me == 1 and a.me == 1, "I am the guest")
	var ids: Array = s.civs.civ_ids()
	s.players[1].trade.meet(s, ids[0], "test")
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo._row(s, ids[0], 0)[Diplo.WARN] = maxi(s.tick, 1)
	s.diplo._row(s, ids[1], 0)[Diplo.WAR] = 1
	a.poll()
	t.check(_cards(m).is_empty(), "the host's wars are not mine: %s" % [_cards(m)])
	s.diplo._row(s, ids[0], 1)[Diplo.WAR] = 1
	a.poll()
	t.check(_cards(m) == ["%s declared war on you!" % a._name(s, ids[0])], "mine is: %s" % [_cards(m)])
	_no_cards(m)
	s.diplo._row(s, ids[1], 1)[Diplo.WAR] = 1
	a.poll()
	var real: String = load("res://sim/trade.gd").civ_name(s, ids[1])
	t.check(_cards(m).size() == 1 and not String(_cards(m)[0]).contains(real), "not met: no name (%s): %s" % [real, _cards(m)])
	_no_cards(m)
	var r = s.relations
	r.pvp_setting = true
	for k in [["offer", 0, 1], ["accept", 1, 0]]:
		r.pact_cmd(s, k[1], {"to": k[2], "op": k[0], "kind": "peace"})
	a.poll()
	t.check(_cards(m).is_empty(), "making peace needs no card: %s" % [_cards(m)])
	r.pact_cmd(s, 0, {"to": 1, "op": "break", "kind": "peace"})
	a.poll()
	a.poll()
	t.check(_cards(m).size() == 1 and String(_cards(m)[0]).ends_with(" broke your peace"), "the host broke it: %s" % [_cards(m)])
	m.net = null
	Contract.unbind_net()                     # else the next test's HUD follows this session
	fake.free()
	_drop(m, keep)

## The card's real button, clicked: the Diplomacy desk at that civ. Red without _press_card in ui/hud.gd.
func scene_test_news_war_button_opens_the_desk(t) -> void:
	for vp in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(393, 852)]:
		var keep: int = GameTheme.ui_scale
		var w := TW._world(t)
		var s = w[0]
		if s == null:
			return
		var cid: int = w[1]
		s.diplo = Diplo.new()
		s.diplo.opened = 1
		var row: Array = s.diplo._row(s, cid, 0)
		var m = _war_main(t, s, vp)
		row[Diplo.WARN] = s.tick
		m.get_node("Alerts").poll()
		m._update_hud()
		var up := _go_up(m, "Diplomacy")
		t.check(up, "%s: the card with its button" % vp)
		if not up:
			_drop(m, keep)
			continue
		_press_go(m)
		var desk: bool = m.civ_desk != null and m.civ_desk.is_open()
		t.check(desk and m.civ_desk.civs.cid == cid, "%s: the desk at that civ" % vp)
		if not desk:
			_drop(m, keep)
			continue
		m._update_hud()
		t.check(_cards(m).is_empty() and not m.hud.notice_box.visible, "%s: and the card is done" % vp)
		m.hud.card("later", "waits")
		m._update_hud()
		t.check(not m.hud.notice_box.visible, "%s: no card over the open desk" % vp)
		m.civ_desk.close()
		m._update_hud()
		t.check(m.hud.notice_box.visible and _cards(m) == ["later"], "%s: it comes up when the desk closes: %s" % [vp, _cards(m)])
		_drop(m, keep)

## "Show" on the army card: the map with the army in the middle. Red without show_on_map in game/main.gd.
func scene_test_news_war_button_shows_the_army(t) -> void:
	var keep: int = GameTheme.ui_scale
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	TW._anger(s, cid)
	var m = _war_main(t, s)
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, CivWar.St.MARCH), "they march")
	var a = m.get_node("Alerts")
	a.poll()
	var h: Dictionary = s.civ_war.host_info(cid)
	m.hud._cards = m.hud._cards.filter(func(c): return String(c.title).contains("army is coming"))
	if not String(m.hud._card.get("title", "")).contains("army is coming"):
		_tick_card(m.hud, 5000)
	m._update_hud()
	var up := _go_up(m, "Show")
	t.check(up, "the army card is up: %s" % m.hud.notice_text)
	if not up:
		_drop(m, keep)
		return
	_press_go(m)
	var at := CivHosts.column_at(h, float(s.tick))
	t.check(m.map_view.visible, "the map is open")
	t.check(absf(m.map_view.mcx - at.x) < 2.0 and absf(m.map_view.mcy - at.y) < 2.0, "the army in the middle: %.1f %.1f, army %s" % [m.map_view.mcx, m.map_view.mcy, at])
	_drop(m, keep)

## Fire and robbery in the same moment: the fire first, then the robbery, not only the fire.
func scene_test_news_fire_and_robbery_both(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	m.hud.notice("The hut is on fire!", "Run.")
	m.hud.card("Bandits robbed your stores!", "They took 40 goods.")
	t.check(m.hud.notice_text.begins_with("The hut") and _cards(m) == ["Bandits robbed your stores!"], "the fire first")
	_tick_card(m.hud, 4500)
	m._update_hud()
	t.check(m.hud.notice_text.contains("They took 40 goods"), "then the robbery: '%s'" % m.hud.notice_text)
	_drop(m, keep)

## v031-join: a stage card stands in the same line as the war cards: one card on the screen at a time, each one seen, a
## fire cuts in and the stage comes back. A stage that opened nothing (no line) still shows its title.
func scene_test_news_stage_card_waits_in_the_same_line(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	var a = _by_hand(m)
	var h = m.hud
	m.settings.alerts["milestone"] = true
	h.card("war", "They declared war.")
	a.last_stage_line = "New: Farm."
	a._stage_notice(3, false)
	t.check(_cards(m) == ["war", "Stage 3 reached"] and h.notice_text == "war: They declared war.", "the stage waits: %s, up: '%s'" % [_cards(m), h.notice_text])
	_tick_card(h, 4500)
	m._update_hud()
	t.check(_cards(m) == ["Stage 3 reached"] and h.notice_text == "Stage 3 reached: New: Farm.", "then the stage: '%s'" % h.notice_text)
	h.card("army", "An army marches.")
	t.check(_cards(m) == ["Stage 3 reached", "army"], "the army waits for the stage: %s" % [_cards(m)])
	h.notice("The house is on fire!", "Run.")
	t.check(h.notice_text.begins_with("The house") and h.cards_waiting() == ["Stage 3 reached", "army"], "a fire cuts in: %s" % [h.cards_waiting()])
	_tick_card(h, 4500)
	m._update_hud()
	t.check(h.notice_text.begins_with("Stage 3 reached") and h.cards_waiting() == ["army"], "the stage comes back: '%s'" % h.notice_text)
	_tick_card(h, 4500)
	m._update_hud()
	t.check(h.notice_text.begins_with("army") and h.cards_waiting().is_empty(), "then the army: '%s'" % h.notice_text)
	_no_cards(m)
	a.last_stage_line = ""
	a._stage_notice(4, false)
	h.refresh_card()
	m._update_hud()
	t.check(_cards(m) == ["Stage 4 reached"] and h.notice_box.visible and h.notice_text == "Stage 4 reached", "a stage with nothing new: %s '%s'" % [_cards(m), h.notice_text])
	_drop(m, keep)
