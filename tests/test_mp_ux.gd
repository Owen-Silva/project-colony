extends RefCounted
## Lane mp-ux: (A) Tab in multiplayer = players list from press to release, single player = People.
## Never show the list while typing. (F) Q stow = one soft ui_click (quieter than a menu click), none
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

## The list alone: press and release, single player, a focused text field, focus loss, backtick unchanged.
func scene_test_tab_hold_vs_tap(t) -> void:
	_done()
	var hud = Hud.new()
	# In a window of a real size: the tests' own is 64 x 64, where the corner's badges fill the width and the notice, which
	# keeps off them (space-small-3), has no room at all.
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(hud)
	hud.set_status("1x")
	var tl = hud.tab_list
	t.check(not tl.tab_down() and not tl.shown, "single player: Tab not taken, no list")
	hud.bind_session(PingTests._six())
	t.check(not tl.is_processing() and not tl.is_processing_input(), "multiplayer, Tab up: no per-frame work, no _input")
	t.check(tl.tab_down() and tl.shown and tl.visible, "multiplayer: Tab press shows the list immediately")
	t.check(not tl.is_processing() and tl.is_processing_input(), "shown: no per-frame work, release watched")
	t.check(tl.title_label.text == "Maple Hollow" and tl.rows.size() == 6, "the same list as backtick (%d rows)" % tl.rows.size())
	var b0: int = tl.builds
	tl.tab_down()
	t.check(tl.shown and tl.builds == b0, "a second press while held keeps the list without rebuilding")
	hud.get_viewport().push_input(_key(KEY_TAB, false))
	t.check(not tl.shown and not tl.visible and not tl.is_processing_input(), "Tab release hides the list")
	tl.tab_down()
	tl.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	t.check(not tl.shown and not tl.is_processing_input(), "focus lost: the press is forgotten")
	# a focused text field: neither key fires
	var field := LineEdit.new()
	hud.root.add_child(field)
	field.grab_focus()
	t.check(tl.tab_down() and not tl.shown and not tl.is_processing_input(), "typing: Tab swallowed, no list")
	tl._unhandled_key_input(_key(TabList.HOLD_KEY))
	t.check(not tl.shown, "typing: backtick shows nothing")
	field.release_focus()
	tl.tab_down()
	field.grab_focus()
	t.check(not tl.shown, "focus moved into a field mid-hold: no list")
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
	# each key keeps the list up when the other is released
	hud.get_viewport().push_input(_key(TabList.HOLD_KEY))
	tl.tab_down()
	hud.get_viewport().push_input(_key(KEY_TAB, false))
	t.check(tl.shown, "backtick still down: Tab release keeps the list")
	tl.tab_down()
	hud.get_viewport().push_input(_key(TabList.HOLD_KEY, false))
	t.check(tl.shown, "Tab still down: backtick release keeps the list")
	hud.bind_session(null)
	hud.set_status("1x")
	t.check(not tl.shown and not tl.is_processing_input(), "back to single player mid-hold: off")
	sv.queue_free()
	_done()

## Through main: only single player toggles People. In multiplayer Tab leaves it closed or open.
func scene_test_main_tab_people(t) -> void:
	_done()
	var m = _main(t, "tab")
	var tl = m.hud.tab_list
	var people: int = m.menus.slot_of("people")
	m.overview.close()
	m._input(_key(KEY_TAB))
	m._unhandled_input(_key(KEY_TAB))
	t.check(m.menus.open_slot() == people and m.overview.is_open() and not tl.shown, "single player: Tab opens People on the press")
	m._input(_key(KEY_TAB, false))
	m._unhandled_input(_key(KEY_TAB))
	t.check(m.menus.open_slot() == -1 and not m.overview.is_open() and not tl.shown, "single player: Tab closes it")
	m._input(_key(KEY_TAB, false))
	m.hud.bind_session(PingTests._six())
	m._unhandled_input(_key(KEY_TAB))
	t.check(tl.visible and m.menus.open_slot() == -1, "multiplayer: press shows the list alone")
	tl._input(_key(KEY_TAB, false))
	t.check(not tl.visible and m.menus.open_slot() == -1 and not m.overview.is_open(), "multiplayer tap: list hidden, People stayed closed")
	m._unhandled_input(_key(KEY_TAB, true, true))
	t.check(not tl.shown, "key repeat starts nothing")
	m._unhandled_input(_key(KEY_4))
	t.check(m.menus.open_slot() == people and m.overview.is_open(), "multiplayer: menu key opens People")
	m._unhandled_input(_key(KEY_TAB))
	t.check(tl.shown and m.overview.is_open(), "multiplayer: Tab shows the list with People still open")
	tl._input(_key(KEY_TAB, false))
	t.check(not tl.shown and m.overview.is_open(), "multiplayer: release leaves People open")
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
