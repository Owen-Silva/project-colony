extends RefCounted
## Lane mp-ux: (A) Tab in multiplayer = hold for the players list (ui/tab_list.gd), tap for People; single player
## unchanged; never while a text field has focus. (F) Q stow = one soft ui_click (quieter than a menu click), none
## with an empty hand.

const TabList = preload("res://ui/tab_list.gd")
const Hud = preload("res://ui/hud.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Contract = preload("res://ui/contract.gd")
const PingTests = preload("res://tests/test_ping_list.gd")
const Sim = preload("res://sim/sim.gd")
const PrewarmT = preload("res://tests/test_prewarm.gd")

static func _key(k: Key, pressed := true, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	e.echo = echo
	return e

static func _done() -> void:
	Contract.unbind_net()
	PlayersPanel.removed_pids.clear()

func _main(t, tag: String):
	Sim.citizens_new_worlds = false
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "mpux_saves_%s/" % tag
	m.worlds_dir = t.tmp_dir + "mpux_worlds_%s/" % tag
	t.root.add_child(m)
	m.settings.path = t.tmp_dir + "mpux_%s.cfg" % tag
	return m

## The list alone: threshold, tap vs hold, single player, a focused text field, focus loss, backtick unchanged.
func scene_test_tab_hold_vs_tap(t) -> void:
	_done()
	var hud = Hud.new()
	t.root.add_child(hud)
	hud.set_status("1x")
	var tl = hud.tab_list
	var taps := [0]
	tl.people_tapped.connect(func(): taps[0] += 1)
	t.check(tl.TAB_HOLD_S >= 0.15 and tl.TAB_HOLD_S <= 0.3, "threshold ~0.2 s (%.2f)" % tl.TAB_HOLD_S)
	t.check(not tl.is_processing(), "idle: no per-frame work")
	# single player: main keeps Tab
	t.check(not tl.tab_down() and tl.tab_held < 0.0 and not tl.is_processing(), "single player: Tab not taken")
	tl.tab_up()
	t.check(taps[0] == 0 and not tl.shown, "single player: nothing")
	hud.bind_session(PingTests._six())
	t.check(not tl.is_processing() and not tl.is_processing_input(), "multiplayer, Tab up: no per-frame work, no _input")
	# tap: released before the threshold
	t.check(tl.tab_down(), "multiplayer: Tab taken")
	t.check(tl.tab_held == 0.0 and tl.is_processing() and tl.is_processing_input(), "Tab down: timing, watching the release")
	tl._process(tl.TAB_HOLD_S - 0.05)
	t.check(not tl.shown and not tl.visible, "under the threshold: no list")
	hud.get_viewport().push_input(_key(KEY_TAB, false))
	t.check(taps[0] == 1 and not tl.shown, "a tap = People once (%d)" % taps[0])
	t.check(tl.tab_held < 0.0 and not tl.is_processing() and not tl.is_processing_input(), "after a tap: all off")
	# a repeat press while pending does not restart the clock
	tl.tab_down()
	tl._process(0.15)
	tl.tab_down()
	t.check(is_equal_approx(tl.tab_held, 0.15), "a second press while held keeps the clock (%.2f)" % tl.tab_held)
	# hold: past the threshold
	tl._process(0.1)
	t.check(tl.shown and tl.visible, "held past the threshold: the list shows")
	t.check(not tl.is_processing() and tl.is_processing_input(), "shown: no per-frame work, release watched")
	t.check(tl.title_label.text == "Maple Hollow" and tl.rows.size() == 6, "the same list as backtick (%d rows)" % tl.rows.size())
	var b0: int = tl.builds
	tl._process(0.5)
	t.check(tl.builds == b0, "held longer: no rebuild")
	hud.get_viewport().push_input(_key(KEY_TAB, false))
	t.check(not tl.shown and not tl.visible and taps[0] == 1, "release hides, no People (taps %d)" % taps[0])
	t.check(not tl.is_processing() and not tl.is_processing_input() and tl.tab_held < 0.0, "after a hold: all off")
	# exactly at the threshold = a hold
	tl.tab_down()
	tl._process(tl.TAB_HOLD_S)
	t.check(tl.shown, "at the threshold: shown")
	tl.tab_up()
	t.check(not tl.shown and taps[0] == 1, "at the threshold: release is not a tap")
	# window focus lost while Tab is down: no list, no People on a later release
	tl.tab_down()
	tl.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	tl.tab_up()
	t.check(taps[0] == 1 and not tl.shown and not tl.is_processing(), "focus lost: the press is forgotten")
	# a focused text field: neither key fires
	var field := LineEdit.new()
	hud.root.add_child(field)
	field.grab_focus()
	t.check(tl.tab_down() and tl.tab_held < 0.0 and not tl.is_processing(), "typing: Tab swallowed, no timer")
	tl._process(1.0)
	tl.tab_up()
	t.check(taps[0] == 1 and not tl.shown, "typing: no list, no People")
	tl._unhandled_key_input(_key(TabList.HOLD_KEY))
	t.check(not tl.shown, "typing: backtick shows nothing")
	# the field takes focus while Tab is down: the threshold does not show over typing
	field.release_focus()
	tl.tab_down()
	field.grab_focus()
	tl._process(0.5)
	t.check(not tl.shown and tl.tab_held < 0.0, "focus moved into a field mid-hold: no list")
	field.release_focus()
	field.queue_free()
	# backtick still works on its own
	hud.get_viewport().push_input(_key(TabList.HOLD_KEY))
	t.check(tl.shown, "backtick still shows the list")
	hud.get_viewport().push_input(_key(TabList.HOLD_KEY, false))
	t.check(not tl.shown and not tl.is_processing_input(), "backtick release hides")
	# the "You are <name>" notice sits where the list opens: it steps aside (time held) while the list is held
	hud.notice("You are Owen, gold", "Your colour is your colony flag.")
	hud.set_status("1x")
	t.check(hud.notice_box.visible, "notice up")
	hud.get_viewport().push_input(_key(TabList.HOLD_KEY))
	hud.set_status("1x")
	t.check(tl.shown and not hud.notice_box.visible, "held list up: notice hidden, not covering it")
	hud.get_viewport().push_input(_key(TabList.HOLD_KEY, false))
	hud.set_status("1x")
	t.check(not tl.shown and hud.notice_box.visible, "list released: notice back")
	hud.notice("x", "", Color(0, 0, 0, 0), 0)
	hud.set_status("1x")
	# backtick shown, Tab pressed and released: no People
	tl._unhandled_key_input(_key(TabList.HOLD_KEY))
	tl.tab_down()
	tl.tab_up()
	t.check(taps[0] == 1, "Tab while the backtick list is up: no People")
	tl.hide_list()
	# unbinding mid-hold forgets it
	tl.tab_down()
	hud.bind_session(null)
	hud.set_status("1x")
	tl.tab_up()
	t.check(taps[0] == 1 and tl.tab_held < 0.0 and not tl.is_processing() and not tl.is_processing_input(), "back to single player: off")
	hud.queue_free()
	_done()

## Through main: single player Tab opens People on the press (unchanged); multiplayer tap opens on the release,
## a tap with People open closes it at once, a hold shows the list and never opens People.
func scene_test_main_tab_people(t) -> void:
	_done()
	var m = _main(t, "tab")
	var tl = m.hud.tab_list
	var people: int = m.menus.slot_of("people")
	m.overview.close()
	m._input(_key(KEY_TAB))
	m._unhandled_input(_key(KEY_TAB))
	t.check(m.menus.open_slot() == people and m.overview.is_open(), "single player: Tab opens People on the press")
	m._input(_key(KEY_TAB, false))
	m._unhandled_input(_key(KEY_TAB))
	t.check(m.menus.open_slot() == -1 and not m.overview.is_open(), "single player: Tab closes it")
	m._input(_key(KEY_TAB, false))
	t.check(tl.tab_held < 0.0 and not tl.is_processing(), "single player: the list's timer never ran")
	m.hud.bind_session(PingTests._six())
	m._unhandled_input(_key(KEY_TAB))
	t.check(m.menus.open_slot() == -1 and not m.overview.is_open(), "multiplayer: nothing on the press")
	t.check(tl.tab_held == 0.0, "multiplayer: the hold clock started")
	tl._process(0.05)
	tl._input(_key(KEY_TAB, false))
	t.check(m.menus.open_slot() == people and m.overview.is_open(), "multiplayer tap: People opens on the release")
	m._unhandled_input(_key(KEY_TAB))
	t.check(m.menus.open_slot() == -1 and not m.overview.is_open() and tl.tab_held < 0.0, "multiplayer tap with People open: closes at once")
	tl._input(_key(KEY_TAB, false))
	t.check(m.menus.open_slot() == -1, "its release reopens nothing")
	m._unhandled_input(_key(KEY_TAB))
	tl._process(0.3)
	t.check(tl.shown and m.menus.open_slot() == -1, "multiplayer hold: the list, not People")
	tl._input(_key(KEY_TAB, false))
	t.check(not tl.shown and m.menus.open_slot() == -1 and not m.overview.is_open(), "hold released: list gone, People never opened")
	m._unhandled_input(_key(KEY_TAB, true, true))
	t.check(tl.tab_held < 0.0, "key repeat starts nothing")
	m.hud.bind_session(null)
	m.hud.set_status("1x")
	m.queue_free()
	_done()

## Q stow: one soft click on the ui bus, quieter than ui_click's own level; an empty hand stays silent.
func scene_test_stow_soft_click(t) -> void:
	var m = _main(t, "stow")
	m.sfx._streams["ui_click"] = PrewarmT._tone()
	m.set_hand("campfire")
	PrewarmT._quiet(m)
	var n0: int = m.sfx.played
	m.stow_hand()
	t.check(m.sfx.played == n0 + 1 and m.sfx.last_id == "ui_click", "Q stows: exactly one click (%d %s)" % [m.sfx.played - n0, m.sfx.last_id])
	t.check(m.sfx.last_group == "ui", "on the ui bus (%s)" % m.sfx.last_group)
	var base: float = m.sfx.base_db("ui_click")
	t.check(m.sfx.last_db <= base + m.STOW_DB + 0.001 and m.sfx.last_db >= base + m.STOW_DB - 1.001,
		"soft: %.1f dB vs ui_click %.1f" % [m.sfx.last_db, base])
	t.check(m.STOW_DB <= -6.0, "at least 6 dB under a menu click (%.1f)" % m.STOW_DB)
	t.check(m.build_kind == "" and m.recent == ["campfire"], "the hand went to the off-hand")
	PrewarmT._quiet(m)
	m.stow_hand()
	t.check(m.sfx.played == n0 + 1, "Q with an empty hand: silent")
	m.swap_hand()
	PrewarmT._quiet(m)
	m._input(_key(KEY_Q))
	m._unhandled_input(_key(KEY_Q))
	m._input(_key(KEY_Q, false))
	t.check(m.sfx.played == n0 + 2 and m.build_kind == "", "the Q key: one more click (%d)" % (m.sfx.played - n0))
	PrewarmT._quiet(m)
	m.sfx.play("ui_click")
	t.check(m.sfx.last_db > base - 1.001, "a menu click keeps its level (%.1f)" % m.sfx.last_db)
	m.queue_free()
