extends RefCounted
## Lane play-fix (play test 2026-12-21): the small things a new friend trips over, at 1280x720 and 1920x1080.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]

# --- helpers (as in test_uifix_hud.gd) ---

func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "play_fix_saves/"
	m.worlds_dir = t.tmp_dir + "play_fix_worlds/"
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

# --- N1: the goal cards beside the F slot ---

func scene_test_goal_cards_stay_beside_f_slot(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var g = load("res://ui/goal_cards.gd").attach(m)
		g.auto_refresh = false
		m.hud_survival.close_help()
		m.recent = ["crate"]
		m._sync_hand()
		for i in 3:
			_sort(m.hud_colony.root)
			_sort(m.hud_survival.root)
		m.menu_bar.place_recent()
		g.refresh()
		_sort(g.root)
		g.refresh()
		var f: Rect2 = m.menu_bar.recent_box.get_global_rect()
		t.check(m.menu_bar.recent_box.is_visible_in_tree() and f.has_area(), "%s: the F slot shows (%s)" % [vp, f])
		t.check(g.shown == "strip" and g.offered.size() == 3, "%s: three cards beside the F slot: %s %s" % [vp, g.shown, g.offered])
		t.check(g.placed.position.x < f.end.x and g.placed.end.x > f.position.x, "%s: the case that hid them: %s over %s" % [vp, g.placed, f])
		for r: Rect2 in m.hud_colony.bottom_rects() + [m.hud_colony.menu_bar_rect(), m.hud_survival.card_rect(), m.hud_colony.top_rect()]:
			t.check(not r.intersects(g.placed), "%s: the cards %s keep off %s" % [vp, g.placed, r])
		# the Controls card holds them back; once it closes they are back by themselves
		m.hud_survival.show_help(60.0)
		_sort(m.hud_survival.root)
		g.refresh()
		t.check(not m.hud_survival.help_rect().intersects(g.placed), "%s: nothing over the Controls card" % vp)
		m.hud_survival.close_help()
		g.refresh()
		g.refresh()
		t.check(g.shown == "strip" and g.form == "", "%s: the Controls card closed: the full cards (%s %s)" % [vp, g.shown, g.form])
		_drop(m, keep)
