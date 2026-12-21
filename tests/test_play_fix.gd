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

# --- 2: the host's invite line and the Build picker ---

## Stands in for the host's session: its status line is a real label, put where the HUD says.
class HostSession extends RefCounted:
	signal roster_changed
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var _label: Label
	func players_info() -> Array:
		return []
	func place_line(y: float, _fs: int, _o: int, _box = null, _ink := Color(0, 0, 0, 0), _f = null, cx := -1.0) -> float:
		_label.size = Vector2(300, 20)
		_label.position = Vector2(cx - 150.0 if cx >= 0.0 else 400.0, y)
		return 20.0

func scene_test_invite_line_keeps_off_build_picker(t) -> void:
	var holder := Node.new()
	t.root.add_child(holder)
	var s := HostSession.new()
	s._label = Label.new()
	s._label.text = "Hosting: invite ABCD-1234"
	holder.add_child(s._label)
	var hud = load("res://ui/hud.gd").new()
	holder.add_child(hud)
	hud.bind_session(s)
	var win := Control.new()
	win.visible = false
	holder.add_child(win)
	hud.add_window(win)
	var view: Vector2 = hud._view()
	win.position = Vector2(4, 0)
	win.size = view - Vector2(8, 4)      # as big as the picker at 1280x720: no room beside it, none under it
	hud._place_session_line()
	t.check(s._label.modulate.a == 1.0, "no window: the invite line shows")
	win.visible = true
	hud._place_session_line()
	t.check(s._label.modulate.a == 0.0, "the picker is open: the invite line is off its tiles (%s)" % s._label.position)
	s._label.text = "Waiting for Sam"
	hud._place_session_line()
	t.check(s._label.modulate.a == 1.0 and s._label.position.y + 20.0 <= view.y + 0.5,
		"another line stays, on screen: %s in %s" % [s._label.position, view])
	s._label.text = "Hosting: invite ABCD-1234"
	win.visible = false
	hud._place_session_line()
	t.check(s._label.modulate.a == 1.0, "the picker is closed: the invite line is back")
	hud.bind_session(null)
	holder.queue_free()

## The real picker is one of the windows the line keeps off.
func scene_test_picker_is_a_hud_window(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t, SIZES[0])
	t.check(m.hud._windows.has(m.inventory.panel), "the Build picker is handed to the HUD")
	# 9: the More menu draws over the health bar, and F1 hides it with the rest of the HUD
	m.menu_bar.open_more()
	var lay: CanvasLayer = m.menu_bar.more.get_canvas_layer_node()
	t.check(lay != null and lay.layer > m.hud_survival.layer and m.menu_bar.more.is_visible_in_tree(),
		"More's layer %d is over the health bar's %d" % [lay.layer if lay != null else -1, m.hud_survival.layer])
	m.hud_colony.root.visible = false
	m.menu_bar._process(0.016)
	t.check(not m.menu_bar.more.is_visible_in_tree(), "the HUD hidden (F1): More goes with it")
	m.hud_colony.root.visible = true
	_drop(m, keep)

# --- 1: storage words ---

class Store extends RefCounted:
	var stock := 0
	var cap := 550
	var coming := 0
	var food := 0
	func stock_total() -> int:
		return stock
	func capacity() -> int:
		return cap
	func storage_free() -> int:
		return maxi(0, cap - stock - coming)
	func food_room() -> int:
		return food
	func food_stored() -> int:
		return 0

func test_storage_word_is_the_banners(t) -> void:
	var S = load("res://ui/survival_hud.gd")
	var c := Store.new()
	c.stock = 543
	c.coming = 7
	t.check(S.goods_room(c) <= 0 and S.storage_word(c, S.goods_room(c)) == "FULL", "543/550 with 7 on the way is full")
	t.check(S.storage_held(c) == "7 on the way", "and says why: '%s'" % S.storage_held(c))
	t.check(S.storage_full_text(c).contains("(543/550, 7 on the way)"), "the banner too: '%s'" % S.storage_full_text(c))
	c.stock = 545
	c.coming = 0
	t.check(S.storage_word(c, S.goods_room(c)) == "Nearly full", "545/550, 5 free: nearly full, not full")
	c.food = 5
	t.check(S.storage_word(c, S.goods_room(c)) == "FULL" and S.storage_held(c) == "5 kept for food",
		"the last 5 are for food: full for goods ('%s')" % S.storage_held(c))
	c.food = 0
	c.stock = 100
	t.check(S.storage_word(c, S.goods_room(c)) == "", "plenty of room: no word")

class ToastBox extends Node:
	var said: Array = []
	func toast(m: String) -> void:
		said.append(m)

class HudHost extends Node:
	var hud = null

func scene_test_storage_nearly_full_toast_once(t) -> void:
	var host := HudHost.new()
	host.hud = ToastBox.new()
	host.add_child(host.hud)
	t.root.add_child(host)
	var h = load("res://ui/survival_hud.gd").new()
	host.add_child(h)
	var c := Store.new()
	var said: Array = host.hud.said
	h._warn_storage(c)
	t.check(said.is_empty(), "an empty store: nothing said")
	c.stock = 500
	for i in 5:
		h._warn_storage(c)
	t.check(said.size() == 1 and String(said[0]).contains("room for 50 more"), "said once: %s" % [said])
	c.stock = 460
	h._warn_storage(c)
	c.stock = 500
	h._warn_storage(c)
	t.check(said.size() == 1, "a small dip does not say it again: %s" % [said])
	c.stock = 100
	h._warn_storage(c)
	c.stock = 520
	h._warn_storage(c)
	t.check(said.size() == 2, "room in between: said again: %s" % [said])
	host.queue_free()

# --- 5: the keys list names each key once for the world you are in ---

func scene_test_pause_menu_keys_for_this_world(t) -> void:
	var S = load("res://ui/survival_hud.gd")
	for cit in [false, true]:
		var txt: String = S.help_text(cit)
		t.check(txt.count("6 ") == 1, "citizens %s: slot 6 once:\n%s" % [cit, txt])
		t.check(txt.contains("P pause") and txt.contains("P on the map: ") and not txt.contains("P power"), "citizens %s: which P is which" % cit)
		for l in txt.split("\n"):
			t.check(l.length() <= 33, "'%s' is %d long" % [l, l.length()])
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t, SIZES[0])
	for cit in [false, true]:
		m.hud_survival.citizens = cit
		m.hud.open_menu("Test")
		var shown: String = m.hud._menu_keys[0].text + "\n" + m.hud._menu_keys[1].text
		t.check(shown == "Controls\n" + S.help_text(cit), "citizens %s: the pause menu shows this world's keys:\n%s" % [cit, shown])
	_drop(m, keep)

# --- 10: cut-off text ---

const HostColony = preload("res://sim/citizens/host_colony.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const WHY_W := 212      # art px of a building row's reason at 1280x720 and 1920x1080 (play test: 636 px at 3x)

func test_crew_row_reasons_fit(t) -> void:
	var src := FileAccess.get_file_as_string("res://sim/citizens/host_colony.gd")
	var a := src.find("func pub_staff_why(")
	var body := src.substr(a, src.find("\nfunc ", a + 10) - a)
	var rx := RegEx.create_from_string('return "([^"]+)"')
	var all: Array = rx.search_all(body).map(func(m): return m.get_string(1))
	t.check(all.size() >= 9, "the reasons are read from pub_staff_why (%d)" % all.size())
	for kind in DC.QUAL_OF_KIND:
		all.append(HostColony.qual_why(kind) + " Nobody on the crew or out of work has it.")
	for why: String in all:
		var f: String = GovScreen.pub_why_face(why)
		t.check(f != "" and f.ends_with(".") and PixelFont.text_width(f) <= WHY_W, "fits: %d '%s'" % [PixelFont.text_width(f), f])
	t.check(GovScreen.pub_why_face(HostColony.qual_why("mine")) == "Needs Crafting 40 or a School credential.",
		"the need without the name: '%s'" % GovScreen.pub_why_face(HostColony.qual_why("mine")))
	t.check(GovScreen.pub_why_face("") == "", "no reason, no words")

func scene_test_tech_card_names_fit(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var ts = m.tech_screen
		ts.open(m.sim)
		for i in 3:
			_sort(ts.root)
		var seen := 0
		for id in ts.cards:
			var l: Label = ts.parts[id].name
			if not l.is_visible_in_tree() or l.size.x <= 0.0:
				continue
			seen += 1
			var w := l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
			t.check(w <= l.size.x + 0.5, "%s: tech card '%s' %.0f px in %.0f" % [vp, l.text, w, l.size.x])
		t.check(seen >= 10, "%s: the cards were measured (%d)" % [vp, seen])
		_drop(m, keep)

# --- 11: the drop-down lists are the game's own; a toast keeps off a waypoint's marker ---

func scene_test_drop_down_list_is_the_games(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var o := OptionButton.new()
		o.add_item("No gift")
		o.add_item("Logs (211 free)")
		m.hud.root.add_child(o)
		var pop := o.get_popup()
		var tip: StyleBox = m.hud.toast_box.get_theme_stylebox(&"panel", &"GameTooltip")
		t.check(pop.get_theme_stylebox(&"panel") == tip, "%s: the open list is the parchment panel" % vp)
		t.check(pop.get_theme_font_size(&"font_size") == m.hud._toast_label.get_theme_font_size(&"font_size") and pop.get_theme_color(&"font_color").get_luminance() < 0.3,
			"%s: dark words at the game's size" % vp)
		t.check(pop.get_theme_icon(&"radio_checked").get_width() == 7 * GameTheme.ui_scale, "%s: its own marks" % vp)
		_drop(m, keep)

func scene_test_toast_keeps_off_waypoint_marker(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		m.hud_survival.close_help()
		_sort(m.hud_colony.root)
		_sort(m.hud_survival.root)
		m.wp_markers.set_process(false)
		m.wp_markers._marks.clear()
		m.hud.toast("Autosaved")
		var plain: Rect2 = m.hud.toast_box.get_global_rect()
		# Home's pin and its two label lines at the top edge, right where the toast goes
		var at := Vector2(plain.get_center().x, plain.position.y)
		m.wp_markers._marks.assign([Rect2(at + Vector2(-20, 0), Vector2(40, 48)), Rect2(at + Vector2(-30, 50), Vector2(60, 20))])
		m.hud.toast("Autosaved")
		var r: Rect2 = m.hud.toast_box.get_global_rect()
		for q: Rect2 in m.wp_markers.mark_rects():
			t.check(not r.intersects(q), "%s: the toast %s keeps off %s" % [vp, r, q])
		t.check(r.position.y > plain.position.y and r.end.y < vp.y * 0.6, "%s: it sits under the marker (%s, plain %s)" % [vp, r, plain])
		m.wp_markers._marks.clear()
		m.hud._place_toast()
		t.check(m.hud.toast_box.get_global_rect().position == r.position, "%s: it stays there while it shows" % vp)
		m.hud.toast("Saved")
		t.check(absf(m.hud.toast_box.get_global_rect().position.y - plain.position.y) < 1.0, "%s: the next toast is back up top" % vp)
		_drop(m, keep)
