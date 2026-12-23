extends RefCounted
## Lane ui-follow: Esc one layer on the title (Options > Sound, text boxes on Create / Multiplayer), the title's
## one-click Continue, the storage-full wording (room kept for food), class words in the news, the Command card
## height. Auto-discovered by tests/run_tests.gd. Uses only user://test_tmp/<pid>/ (removed afterwards).

const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")
const GameTheme = preload("res://ui/game_theme.gd")

var TMP := "user://test_tmp/%d/" % OS.get_process_id()
var ROOT := TMP + "worlds_test_ui_follow/"
var PREFS := TMP + "ui_prefs_test_ui_follow.cfg"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

func _rm(dir: String) -> void:
	if DirAccess.dir_exists_absolute(dir):
		WorldStore._remove_tree(dir)

func _menu(t):
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)
	var m = TitleMenu.new()
	m.store = WorldStore.new(ROOT)
	var p = UiPrefs.new()
	p.path = PREFS
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	return m

func _done(m) -> void:
	m.get_parent().remove_child(m)
	m.free()
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)

static func _esc() -> InputEventKey:
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = KEY_ESCAPE
	e.physical_keycode = KEY_ESCAPE
	return e

# --- Item 1: Esc on Options > Sound goes back to Options ----------------------------------------------

func test_options_back_one_layer(t) -> void:
	var o = OptionsPanel.new()
	t.check(o.has_method("back"), "OptionsPanel.back exists")
	t.check(not o.back(), "no Sound page built: back() is not handled here (caller closes Options)")
	o.free()

func scene_test_title_esc_sound_goes_to_options(t) -> void:
	var m = _menu(t)
	m.show_page("options")
	var o = m._options
	o.show_sound_page(true)
	t.check(o.sound_page.visible, "Sound page open")
	m.back()
	t.check(m.current_page() == "options" and not o.sound_page.visible, "Esc on Sound -> Options: %s, sound %s" % [m.current_page(), o.sound_page.visible])
	m.back()
	t.check(m.current_page() == "home", "Esc on Options -> home: %s" % m.current_page())
	_done(m)

# --- Item 2: Esc with a focused text box goes back one page --------------------------------------------

func scene_test_title_esc_in_text_box(t) -> void:
	var m = _menu(t)
	m.show_page("worlds")
	m.show_page("create")
	m._name_edit.grab_focus()
	m._input(_esc())
	t.check(m.current_page() == "worlds", "Esc in Create's name box -> worlds: %s" % m.current_page())
	if m._pages.has("multiplayer"):
		m.show_page("multiplayer")
		var le: LineEdit = null
		for n in m._pages["multiplayer"].find_children("*", "LineEdit", true, false):
			if (n as LineEdit).is_visible_in_tree():
				le = n
				break
		if le != null:
			le.grab_focus()
			m._input(_esc())
			t.check(m.current_page() == "home", "Esc in a Multiplayer text box -> home: %s" % m.current_page())
	# home: Esc does nothing (and a text box elsewhere is not ours)
	m.show_page("home")
	m._input(_esc())
	t.check(m.current_page() == "home", "home stays home")
	_done(m)

# --- Item 3: one-click Continue --------------------------------------------------------------------------

func scene_test_title_continue_last_world(t) -> void:
	var m = _menu(t)
	var btn: Button = m.find_child("ContinueLast", true, false)
	t.check(btn != null and not btn.visible, "no worlds: no Continue button")
	t.check(not m.continue_last(), "no worlds: continue_last is a no-op")
	var a: Dictionary = m.store.create_world("Alpha", 11, Defs.Difficulty.CHILL, "Veyra")
	var b: Dictionary = m.store.create_world("Bravo", 22, Defs.Difficulty.CHILL, "Veyra")
	m.show_page("worlds")
	m.show_page("home")
	var last: Dictionary = m.last_world()
	t.check(not last.is_empty(), "a last world")
	t.check(btn.visible and btn.text == TitleMenu.continue_text(last), "Continue shows the last world: %s" % btn.text)
	var got := [""]
	m.play_world.connect(func(id: String): got[0] = id)
	t.check(m.continue_last(), "continue_last plays")
	t.check(got[0] == String(last.id), "play_world(last id) in one call: %s vs %s" % [got[0], last.id])
	m.show_page("options")
	t.check(not btn.visible, "Continue hidden off the home page")
	t.check(TitleMenu.continue_text({"name": "A very long world name that runs on"}).length() <= 37, "long names are cut")
	_done(m)

## valley_dawn's Quit ran under Continue at 1280x720 (UIX verify_title_home): Continue steps up above a design button.
func scene_test_title_continue_dodges_design_buttons(t) -> void:
	var m = _menu(t)
	m.store.create_world("Alpha", 11, Defs.Difficulty.CHILL, "Veyra")
	m.show_page("worlds")
	m.show_page("home")
	var btn: Button = m.find_child("ContinueLast", true, false)
	m._dodge_continue()
	var corner := Rect2(btn.global_position, btn.size)
	t.check(btn.visible and corner.size.x > 0.0, "Continue shown in the corner: %s" % corner)
	var blocker := Button.new()
	blocker.name = "QaBlocker"
	m.design.add_child(blocker)
	blocker.global_position = corner.position + Vector2(-20, 0)
	blocker.size = corner.size + Vector2(20, 0)
	t.check(not m.continue_clear_of_design(), "the blocker covers the corner before the dodge")
	m._dodge_continue()
	var now := Rect2(btn.global_position, btn.size)
	t.check(m.continue_clear_of_design(), "Continue clear of every design button: %s vs %s" % [now, blocker.get_global_rect()])
	t.check(now.end.y <= blocker.get_global_rect().position.y, "Continue sits above the blocker")
	blocker.queue_free()
	m.design.remove_child(blocker)
	m._dodge_continue()
	t.check(is_equal_approx(btn.global_position.y, corner.position.y), "back in the corner once the way is clear")
	_done(m)

## v0.2.1: the home page carries the exact line "Not meant for children under 13." (a quiet footer line, every
## design), clear of every design button / bar strip and Continue; it steps up above a blocker; off the home page
## it is hidden. Cloud shots: tools/title_shot.gd at 1920x1080 and 1280x720.
func scene_test_title_age_note(t) -> void:
	# Headless runs a 64x64 window (gate 1 failed on it), so the menu lives in its own SubViewport at real sizes.
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)
	var m = TitleMenu.new()
	m.store = WorldStore.new(ROOT)
	var p = UiPrefs.new()
	p.path = PREFS
	m.prefs = p
	m.version_text = "test build"
	sv.add_child(m)
	m.open()
	m.store.create_world("Alpha", 11, Defs.Difficulty.CHILL, "Veyra")
	m.show_page("worlds")
	m.show_page("home")
	var l: Label = m.find_child("AgeNote", true, false)
	t.check(l != null and l.text == "Not meant for children under 13.", "the exact under-13 line: %s" % (l.text if l else "none"))
	if l == null:
		_done(m)
		sv.free()
		return
	for size: Vector2i in [Vector2i(1920, 1080), Vector2i(1280, 720)]:
		sv.size = size
		for id in HomeLoader.list_designs():
			m.set_design(id)
			m._dodge_continue()
			m._place_age_note()
			t.check(l.visible and m.age_note_clear(), "%s %s: age line on screen and clear of the design: %s" % [size, id, Rect2(l.position, l.size)])
	var base := Rect2(l.position, l.size)
	var blocker := Button.new()
	blocker.name = "QaBlocker"
	m.design.add_child(blocker)
	blocker.global_position = base.position + Vector2(-10, -4)
	blocker.size = base.size + Vector2(20, 8)
	t.check(not m.age_note_clear(), "the blocker covers the line before the step-up")
	m._place_age_note()
	t.check(m.age_note_clear() and l.position.y + l.size.y <= blocker.get_global_rect().position.y, "the line steps up above the blocker")
	m.design.remove_child(blocker)
	blocker.free()
	m.show_page("options")
	t.check(not l.visible, "hidden off the home page")
	m.show_page("home")
	t.check(l.visible, "back on the home page")
	_done(m)
	sv.free()

## Item 9: news class words agree with their counts ("1 skilled worker", not "1 skilled workers").
func test_news_class_words_agree_with_count(t) -> void:
	var News = load("res://sim/econ/news.gd")
	var DE = load("res://sim/econ/defs_econ.gd")
	var n = News.new()
	var hire1: String = n.text_of({"kind": DE.NewsKind.HIRE, "subject": 1, "a": 1})
	t.check(hire1.begins_with("1 skilled worker hired"), "one hire: %s" % hire1)
	var hire3: String = n.text_of({"kind": DE.NewsKind.HIRE, "subject": 1, "a": 3})
	t.check(hire3.begins_with("3 skilled workers hired"), "three hires: %s" % hire3)
	var lay1: String = n.text_of({"kind": DE.NewsKind.LAYOFF, "subject": 0, "a": 1})
	t.check(lay1.begins_with("1 labourer lost their job:"), "one layoff: %s" % lay1)
	var mig1: String = n.text_of({"kind": DE.NewsKind.MIGRATION, "subject": 3, "a": 1, "b": 0})
	t.check(mig1.begins_with("1 labourer became an owner"), "one class move: %s" % mig1)
	var mig2: String = n.text_of({"kind": DE.NewsKind.MIGRATION, "subject": 2, "a": 4, "b": 5})
	t.check(mig2.begins_with("1 professional moved to town"), "one arrival: %s" % mig2)
	t.check(News._cls(2, 2) == "professionals" and News._cls(9, 1) == "person", "plural default, unknown class")

## Item 7: the Colonists line's hover is off while a full screen is up, back on after.
func scene_test_colonists_tip_off_under_screens(t) -> void:
	var Sim = load("res://sim/sim.gd")
	Sim.citizens_new_worlds = true
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "uifollow_saves/"
	m.worlds_dir = t.tmp_dir + "uifollow_worlds/"
	t.root.add_child(m)
	Sim.citizens_new_worlds = false
	var h = m.hud_colony
	var rl: Label = h.res_label
	rl.tooltip_text = "who the counts are"
	h._sync_res_tip()
	t.check(not h.screen_up(), "no screen open at the start")
	t.check(rl.mouse_filter == Control.MOUSE_FILTER_PASS, "hover on over the game")
	m.overview.open(m.sim)
	h._sync_res_tip()
	t.check(h.screen_up() and rl.mouse_filter == Control.MOUSE_FILTER_IGNORE, "hover off under the overview")
	t.check(rl.visible, "the line itself stays shown")
	m.overview.close()
	h._sync_res_tip()
	t.check(not h.screen_up() and rl.mouse_filter == Control.MOUSE_FILTER_PASS, "hover back after it closes")
	m.free()

## Item 5: storage is full for goods while free space is held for food (colony.room_for); the banner says so.
class FakeStore:
	var cap := 740
	var stock := 583
	var food := 0
	var food_room_n := 370
	func stock_total() -> int: return stock
	func capacity() -> int: return cap
	func storage_free() -> int: return cap - stock
	func food_room() -> int: return food_room_n
	func food_stored() -> int: return food

func test_storage_full_names_food_room(t) -> void:
	var SH = load("res://ui/survival_hud.gd")
	var c := FakeStore.new()
	t.check(SH.goods_room(c) == 0 and SH.food_kept(c) == 157, "583/740, 370 food room, no food: goods full, 157 kept (%d, %d)" % [SH.goods_room(c), SH.food_kept(c)])
	var txt: String = SH.storage_full_text(c)
	t.check(txt.contains("583/740") and txt.contains("157 kept for food") and txt.contains("production"), "banner: " + txt)
	c.food = 300                       # food fills most of its room: 87 free for goods
	t.check(SH.goods_room(c) == 87 and SH.food_kept(c) == 70, "with food stored: %d, %d" % [SH.goods_room(c), SH.food_kept(c)])
	c.stock = 740
	t.check(not SH.storage_full_text(c).contains("kept for food"), "truly full: the plain banner")

## Item 8: a card that moves up or left keeps its one-row size (the size was read after offset_left / _top moved,
## so it stretched to its old bottom-right corner: 182 px tall at 1280 once the STORAGE FULL banner went away).
func scene_test_command_card_keeps_its_size_when_moved(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "uifollow_saves8/"
	m.worlds_dir = t.tmp_dir + "uifollow_worlds8/"
	var sv := SubViewport.new()             # the smallest window the game is made for (the headless one is phone narrow)
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(m)
	var was: int = GameTheme.ui_scale
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	var cm = m.command
	cm.ui.visible = true
	for compact in [false, true]:
		cm._set_compact(compact)
		var want: Vector2 = cm.card.get_combined_minimum_size()
		# map-1222: the letters-only card says one short word under each letter
		for kind in cm.buttons:
			var b: Button = cm.buttons[kind]
			var l: Label = b.get_node("Word")
			t.check(l.visible == compact, "compact %s: the word under '%s' is %s" % [compact, b.text, "shown" if compact else "hidden"])
			if compact:
				var say := String(cm._full_text[kind]).get_slice(" ", 0).get_slice("-", 0)
				t.check(l.text == say and l.text.length() >= 3 and l.text != b.text, "'%s' under '%s'" % [l.text, b.text])
				t.check(b.get_combined_minimum_size().x >= l.get_combined_minimum_size().x, "'%s' fits its button (%s in %s)" % [l.text, l.get_combined_minimum_size(), b.get_combined_minimum_size()])
		cm._put_card(Vector2(300, 400))
		cm._put_card(Vector2(100, 60))      # up and to the left of where it was
		var got: Vector2 = cm.card.size
		t.check(got.distance_to(want) < 0.5, "compact %s: one row after moving up-left (%s vs %s)" % [compact, got, want])
		t.check(cm.card.get_global_rect().position.distance_to(Vector2(100, 60)) < 0.5, "compact %s: at the new spot" % compact)
		t.check(got.y <= 40.0 * GameTheme.ui_scale, "compact %s: a short row (%.0f px at scale %d)" % [compact, got.y, GameTheme.ui_scale])
	sv.size = Vector2i(393, 720)            # a phone-narrow window: the letters alone, so the short card still fits
	cm._set_compact(true)
	for kind in cm.buttons:
		t.check(not (cm.buttons[kind].get_node("Word") as Label).visible, "narrow window: no word under '%s'" % cm.buttons[kind].text)
	sv.free()
	GameTheme.ui_scale = was
