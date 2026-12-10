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
