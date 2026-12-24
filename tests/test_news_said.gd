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
