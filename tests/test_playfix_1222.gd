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
