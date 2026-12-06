extends RefCounted
## Lane helpfix: the controls card (More > Controls) never closed (Owen: "I opened controls and now it won't go
## away"). Opened from More it stays until closed: Esc (before the pause menu), More > Controls again, its x, or
## any menu-bar key but More itself. The world-start show keeps its HELP_SECONDS timer, which runs while paused.

const SurvivalHud = preload("res://ui/survival_hud.gd")

func _key(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.pressed = true
	return e

## A fresh game with the world-start card put away, then More > Controls.
func _main_with_card(t):
	var m = t._new_main()
	m.hud_survival.help.visible = false
	m._more_action("help")
	t.check(m.hud_survival.help.visible, "More > Controls did not show the card")
	return m

func scene_test_help_esc_closes_before_pause_menu(t) -> void:
	var m = _main_with_card(t)
	m.escape()
	t.check(not m.hud_survival.help.visible, "Esc left the controls card up")
	t.check(not m.hud.menu_open(), "Esc opened the pause menu instead of just closing the card")
	m.escape()
	t.check(m.hud.menu_open(), "the next Esc did not open the pause menu")
	m.queue_free()

func scene_test_help_more_controls_toggles(t) -> void:
	var m = _main_with_card(t)
	m._more_action("help")
	t.check(not m.hud_survival.help.visible, "More > Controls again did not close the card")
	m._more_action("help")
	t.check(m.hud_survival.help.visible, "More > Controls a third time did not reopen it")
	m.queue_free()

func scene_test_help_close_button(t) -> void:
	var m = _main_with_card(t)
	var x = m.hud_survival.get("help_close")
	t.check(x is Button, "the card has no close button")
	if x is Button:
		t.check(x.tooltip_text == "Close (Esc)", "close tooltip '%s'" % x.tooltip_text)
		t.check(x.is_visible_in_tree() and m.hud_survival.help.is_ancestor_of(x), "the x is not on the card")
		x.pressed.emit()
		t.check(not m.hud_survival.help.visible, "the x did not close the card")
	m.queue_free()

func scene_test_help_menu_bar_key_closes(t) -> void:
	var m = _main_with_card(t)
	m._screen_key(_key(KEY_9))   # More itself holds the Controls toggle: the card stays
	t.check(m.hud_survival.help.visible, "opening More closed the card")
	m._screen_key(_key(KEY_9))
	var i: int = m.menus.slot_of("map")
	m._screen_key(_key(KEY_1 + i))
	t.check(not m.hud_survival.help.visible, "menu-bar key %d left the controls card up" % (i + 1))
	m.press_menu(i)
	m.queue_free()

func scene_test_help_from_more_has_no_timer(t) -> void:
	var m = _main_with_card(t)
	m.hud_survival._process(SurvivalHud.HELP_SECONDS + 15.0)
	t.check(m.hud_survival.help.visible, "the card opened from More hid itself on a timer")
	m.queue_free()

func scene_test_help_world_start_timer_runs_while_paused(t) -> void:
	var m = t._new_main()
	m.hud_survival.help.visible = false
	m.escape()                   # the pause menu, which pauses the sim
	t.check(m.hud.menu_open(), "Esc did not open the pause menu")
	for _i in 4:
		m._process(0.05)   # the pause command lands at the next tick boundary
	t.check(m.sim.paused, "the pause menu did not pause the sim")
	m.hud_survival.show_help()   # the world-start show (start_new_game), now while paused
	var tree: SceneTree = m.get_tree()
	tree.paused = true
	t.check(m.hud_survival.can_process(), "the HUD (and its card timer) stops while the tree is paused")
	tree.paused = false
	m.hud_survival._process(SurvivalHud.HELP_SECONDS + 1.0)
	t.check(not m.hud_survival.help.visible, "the world-start card did not hide after HELP_SECONDS while paused")
	m.queue_free()
