extends RefCounted
## Lane ui-follow: Esc one layer on the title (Options > Sound, text boxes on Create / Multiplayer), the title's
## one-click Continue, the storage-full wording (room kept for food), class words in the news, the Command card
## height. Auto-discovered by tests/run_tests.gd. Uses only user://test_tmp/<pid>/ (removed afterwards).

const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")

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
