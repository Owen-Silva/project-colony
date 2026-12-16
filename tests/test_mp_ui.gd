extends RefCounted
## Multiplayer UI (lane mp-ui-s4): the Players panel (rows, host-only buttons, kick / ban / new code through to the
## session), the HUD players chip (hidden in single player, redraws on roster_changed only), roster toasts
## (joined / left / removed by the host), the People screen's Players button and host-only console cheats.

const Contract = preload("res://ui/contract.gd")
const Console = preload("res://ui/console.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Hud = preload("res://ui/hud.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const GameTheme = preload("res://ui/game_theme.gd")

## Stands in for the session (duck-typed like game/net): roster_changed, role, code, my_pid, players_info(), and
## kick / ban / rotate_code that record their calls. `quiet` = never emit (a client's session).
class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var list: Array = []
	var quiet := false
	var calls: Array = []
	func players_info() -> Array:
		return list.duplicate(true)
	func _find(pid: int):
		for p in list:
			if int(p.pid) == pid:
				return p
		return null
	func changed() -> void:
		if not quiet:
			roster_changed.emit()
	func kick(pid: int) -> String:
		calls.append(["kick", pid])
		var p = _find(pid)
		if p == null or not p.online:
			return "That player is not here."
		if p.host:
			return "The host cannot remove themselves."
		p.online = false
		changed()
		return ""
	func ban(pid: int) -> String:
		calls.append(["ban", pid])
		var p = _find(pid)
		if p == null:
			return "No player key is known for that colony."
		p.online = false
		p.banned = true
		changed()
		return ""
	func rotate_code() -> String:
		calls.append(["rotate"])
		code = "WXYZ-9876"
		return code

static func _p(pid: int, nm: String, civ: String, on: bool, me := false, host := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": civ, "color": pid, "online": on, "host": host, "me": me, "banned": false,
		"ping": -1, "late": false}

## Three players: me = the host (pid 0), Mia online, Leo offline.
static func _three(role := "host") -> FakeSession:
	var s := FakeSession.new()
	s.role = role
	s.list = [_p(0, "Owen", "Riverfolk", true, role == "host", true), _p(1, "Mia", "Stonehold", true, role == "client"),
		_p(2, "Leo", "Ashen", false)]
	s.my_pid = 0 if role == "host" else 1
	return s

static func _done() -> void:
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()

# --- Pure --------------------------------------------------------------------------------------------------------

func test_roster_news(t) -> void:
	var a := [_p(0, "Owen", "", true, true, true), _p(1, "Mia", "", true)]
	var seen := Hud.roster_snapshot(a)
	t.check(Hud.roster_news(seen, a, {}) == "", "no change, no toast")
	var b := [_p(0, "Owen", "", true, true, true), _p(1, "Mia", "", true), _p(2, "Leo", "", true)]
	t.check(Hud.roster_news(seen, b, {}) == "Leo joined", "join: %s" % Hud.roster_news(seen, b, {}))
	var c := [_p(0, "Owen", "", true, true, true), _p(1, "Mia", "", false)]
	t.check(Hud.roster_news(seen, c, {}) == "Mia left", "leave: %s" % Hud.roster_news(seen, c, {}))
	t.check(Hud.roster_news(seen, c, {1: true}) == "Mia was removed by the host", "kick: %s" % Hud.roster_news(seen, c, {1: true}))
	var d := [_p(0, "Owen", "", true, true, true), _p(1, "Mia", "", false)]
	d[1].banned = true
	t.check(Hud.roster_news(seen, d, {}) == "Mia was removed by the host", "ban reads as removed")
	var e := [_p(0, "Owen", "", false, true, true), _p(1, "Mia", "", true)]
	t.check(Hud.roster_news(seen, e, {}) == "", "my own row never toasts")
	var f := [_p(0, "Owen", "", true, true, true)]
	t.check(Hud.roster_news(seen, f, {}) == "Mia left", "a vanished row reads as left")
	var g := [_p(0, "Owen", "", true, true, true), _p(1, "", "", true)]
	t.check(Hud.roster_news({}, g, {}) == "Player 2 joined", "nameless player: %s" % Hud.roster_news({}, g, {}))
	var h := [_p(0, "Owen", "", true, true, true), _p(1, "Mia", "", true), _p(2, "Leo", "", true)]
	h[2]["landing"] = true   # JOINSPREAD: Leo is in, his colony still finding a place to land
	t.check(Hud.roster_news(seen, h, {}) == "Leo is on the way: finding a place to land", "landing: %s" % Hud.roster_news(seen, h, {}))
	var h2 := [_p(0, "Owen", "", true, true, true), _p(1, "Mia", "", true), _p(2, "Leo", "", true)]
	t.check(Hud.roster_news(Hud.roster_snapshot(h), h2, {}) == "", "landing -> landed is no news")

func test_console_host_only(t) -> void:
	var r: Dictionary = Console.parse("/speed 2", 3, 0, false)
	t.check(r.error and r.cmd == null and String(r.reply) == Console.HOST_ONLY, "client cheat refused: %s" % r.reply)
	for line in ["/give wood 10", "/time set day", "unlockall", "/sandbox on"]:
		r = Console.parse(line, 3, 0, false)
		t.check(String(r.reply) == Console.HOST_ONLY, "client refused: %s" % line)
	r = Console.parse("/seed", 3, 77, false)
	t.check(not r.error and String(r.reply) == "Seed: 77", "client may read the seed")
	r = Console.parse("/help", 3, 0, false)
	t.check(not r.error, "client may read help")
	r = Console.parse("/nope", 3, 0, false)
	t.check(String(r.reply).begins_with("Unknown command"), "unknown stays unknown for a client")
	r = Console.parse("/speed 2", 3, 0, true)
	t.check(not r.error and r.cmd is Dictionary, "host cheat works")
	r = Console.parse("/speed 2", 3, 0)
	t.check(not r.error and r.cmd is Dictionary, "single player (no host arg) unchanged")

func test_friendly_errors(t) -> void:
	t.check(PlayersPanel.friendly("That player is not here.", "Leo").begins_with("Leo is not online"), "not here")
	t.check(PlayersPanel.friendly("The host cannot ban themselves.", "Owen").begins_with("You are the host"), "self ban")
	t.check(PlayersPanel.friendly("No player key is known for that colony.", "Leo").contains("can't be banned"), "no key")
	t.check(PlayersPanel.friendly("Something else.", "X") == "Something else.", "unknown text passes through")

# --- Scene -------------------------------------------------------------------------------------------------------

func scene_test_panel_rows_host(t) -> void:
	var s := _three()
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.is_open() and p.rows.size() == 3, "three rows: %d" % p.rows.size())
	t.check(p.count_label.text == "2/6 online", "count: %s" % p.count_label.text)
	var r0: Node = p.rows[0]
	t.check(String(r0.get_node("Name").text).ends_with("(you)"), "my row says (you)")
	t.check(r0.has_node("HostMark"), "host row marked")
	t.check(not p.rows[1].has_node("HostMark"), "guest row unmarked")
	t.check(p.rows[2].get_node("Status").text == "Offline" and p.rows[1].get_node("Status").text == "Online", "online / offline")
	t.check(p.rows[2].get_node("Civ").text == "Ashen", "civ shown")
	t.check(p.host_box.visible and p.code_label.text == "ABCD-1234", "host sees the invite code")
	t.check(p.buttons.has("kick_1") and p.buttons.has("ban_1"), "host can kick / ban an online guest")
	t.check(not p.buttons.has("kick_2") and p.buttons.has("ban_2"), "offline guest: ban only")
	t.check(not p.buttons.has("kick_0") and not p.buttons.has("ban_0"), "no buttons on my own (host) row")
	t.check(not r0.has_node("Kick") and not r0.has_node("Ban"), "my row has no buttons")
	p.close()
	t.check(not p.is_open() and not p.root.visible, "closes")
	p.queue_free()
	_done()

func scene_test_panel_client_view(t) -> void:
	var s := _three("client")
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.rows.size() == 3, "client sees every row")
	t.check(String(p.rows[1].get_node("Name").text).ends_with("(you)"), "client's own row says (you)")
	t.check(p.rows[0].has_node("HostMark"), "client sees who hosts")
	t.check(not p.host_box.visible, "no invite code box for a client")
	var any := false
	for k in p.buttons.keys():
		if String(k).begins_with("kick_") or String(k).begins_with("ban_"):
			any = true
	t.check(not any, "no kick / ban for a client")
	t.check(p.kick_player(2) != "" and s.calls.is_empty(), "client kick never reaches the session")
	t.check(p.new_code() != "" and s.calls.is_empty(), "client cannot rotate the code")
	p.queue_free()
	_done()

func scene_test_panel_actions(t) -> void:
	var s := _three()
	var p = PlayersPanel.new()
	t.root.add_child(p)
	var removing: Array = []
	p.removing.connect(func(pid): removing.append(pid))
	p.open(s)
	var b0: int = p.builds
	p.buttons["kick_1"].pressed.emit()
	t.check(s.calls.size() == 1 and s.calls[0] == ["kick", 1], "Kick calls session.kick: %s" % str(s.calls))
	t.check(removing == [1], "removing sent before the call")
	t.check(p.builds == b0 + 1, "roster_changed redraws once: %d -> %d" % [b0, p.builds])
	t.check(p.rows[1].get_node("Status").text == "Offline", "kicked player now offline")
	t.check(p.msg_label.visible and p.msg_label.text.begins_with("Mia was removed"), "kick message: %s" % p.msg_label.text)
	var mv := Button.new()                           # stand-ins for row 2's Move / Link (FakeSession has neither)
	p.add_child(mv)
	p.buttons["move_2"] = mv
	p.buttons["ban_1"].pressed.emit()
	t.check(p.buttons["ban_1"].text == "Ban for good?", "Ban on row 1 asks")
	p.buttons["ban_2"].pressed.emit()
	t.check(s.calls.size() == 1, "first Ban press only asks")
	t.check(p.buttons["ban_1"].text == "Ban", "asking on another row puts row 1 back to Ban")
	t.check(not mv.visible, "the asking row's Move / Link step aside so the house name stays in view")
	t.check(p.buttons["ban_2"].text == "Ban for good?", "Ban asks to confirm")
	t.check(p.msg_label.text.begins_with("Press again to ban"), "the ask replaces the last action's line: %s" % p.msg_label.text)
	p.buttons["ban_2"].pressed.emit()
	t.check(s.calls.size() == 2 and s.calls[1] == ["ban", 2], "second press bans: %s" % str(s.calls))
	t.check(p.rows[2].get_node("Status").text == "Banned", "banned row shown")
	t.check(not p.buttons.has("ban_2"), "no buttons on a banned row")
	p.buttons["new_code"].pressed.emit()
	t.check(s.calls[-1] == ["rotate"] and p.code_label.text == "WXYZ-9876", "New invite code rotates: %s" % p.code_label.text)
	s.list[1].online = true                       # Mia back, then a refused kick (the fake says she is gone)
	var err: String = p.kick_player(7)
	t.check(err != "" and p.msg_label.text == err and not PlayersPanel.removed_pids.has(7), "refusal shown, not remembered: %s" % err)
	var frames: int = p.builds
	for i in 20:
		p.notification(Node.NOTIFICATION_PROCESS)
	t.check(p.builds == frames, "no per-frame rebuilds")
	p.queue_free()
	_done()

func scene_test_hud_chip_and_toasts(t) -> void:
	_done()
	var hud = Hud.new()
	t.root.add_child(hud)
	hud.set_status("1x")
	t.check(hud.players_chip != null and not hud.players_chip.visible, "single player: no chip")
	var s := _three()
	hud.bind_session(s)
	hud.set_status("1x")
	t.check(hud.players_chip.visible, "multiplayer: chip shown")
	t.check(hud.players_chip.label.text == "2/6 online", "chip text: %s" % hud.players_chip.label.text)
	t.check(hud.players_chip.dots.get_child_count() == 3, "one dot per player")
	t.check(hud._toast == "", "binding a session makes no toast")
	var b0: int = hud.players_chip.builds
	for i in 30:
		hud.set_status("1x")
	t.check(hud.players_chip.builds == b0, "per-frame set_status never redraws the chip")
	s.list.append(_p(3, "Ana", "Tidewater", true))
	s.roster_changed.emit()
	t.check(hud.players_chip.builds == b0 + 1, "roster_changed redraws the chip once")
	t.check(hud._toast == "Ana joined", "join toast: %s" % hud._toast)
	t.check(hud.players_chip.label.text == "3/6 online", "chip follows: %s" % hud.players_chip.label.text)
	s.list[3].online = false
	s.roster_changed.emit()
	t.check(hud._toast == "Ana left", "leave toast: %s" % hud._toast)
	hud.open_players()
	var p = hud.players_panel
	t.check(p != null and p.is_open() and p.session == s, "chip click opens the Players panel")
	var pb: int = p.builds
	for i in 10:
		hud.set_status("1x")
	t.check(p.builds == pb, "open panel: no per-frame rebuilds")
	p.kick_player(1)
	t.check(hud._toast == "Mia was removed by the host", "kick toast: %s" % hud._toast)
	hud.players_chip.pressed.emit()
	t.check(p.is_open(), "chip press keeps the panel open")
	var c := FakeSession.new()                  # a client: its session never emits; the 1 s backstop redraws
	c.quiet = true
	c.role = "client"
	c.my_pid = 1
	c.list = [_p(0, "Owen", "", true, false, true), _p(1, "Mia", "", true, true)]
	hud.bind_session(c)
	hud.set_status("1x")
	t.check(hud.players_chip.label.text == "2/6 online", "client chip: %s" % hud.players_chip.label.text)
	c.list.append(_p(2, "Leo", "", true))
	hud._roster_poll_at = 0
	hud.set_status("1x")
	t.check(hud._toast == "Leo joined" and hud.players_chip.label.text == "3/6 online", "client backstop: %s" % hud._toast)
	hud.status_off("f1", true)
	t.check(not hud.players_chip.visible, "F1 hides the chip")
	hud.status_off("f1", false)
	hud.bind_session(null)
	hud.set_status("1x")
	t.check(not hud.players_chip.visible, "back to single player: chip hidden")
	if p != null and is_instance_valid(p):
		p.queue_free()
	hud.queue_free()
	_done()

func scene_test_people_players_button(t) -> void:
	_done()
	var ps = PeopleScreen.new()
	ps.sim_getter = func(): return null
	t.root.add_child(ps)
	ps.open()
	t.check(ps.players_btn != null and not ps.players_btn.visible, "single player: no Players button")
	ps.close()
	var s := _three()
	Contract.bind_net(s)
	ps.open()
	t.check(ps.players_btn.visible, "multiplayer: Players button shown")
	ps.players_btn.pressed.emit()
	var p = PlayersPanel.find(ps)
	t.check(p != null and p.is_open() and p.session == s and p.rows.size() == 3, "Players button opens the panel")
	ps.close()
	t.check(not p.is_open(), "closing People closes the panel")
	p.queue_free()
	ps.queue_free()
	_done()

func scene_test_console_client_refused(t) -> void:
	_done()
	var c = Console.new()
	t.root.add_child(c)
	var got: Array = []
	c.command.connect(func(cmd): got.append(cmd))
	c.submit("/speed 2")
	t.check(got.size() == 1, "single player cheat goes through")
	var s := _three("client")
	Contract.bind_net(s)
	c.submit("/speed 3")
	t.check(got.size() == 1, "client cheat refused")
	s.role = "host"
	c.submit("/speed 3")
	t.check(got.size() == 2, "host cheat goes through")
	c.queue_free()
	_done()

## Lane mp-quit-polish-hud: a session with a status line (net/session.gd place_line); records where the HUD put it.
class FakeLineSession extends FakeSession:
	var placed: Array = []
	func place_line(y: float, font_px: int, outline_px: int, chip_box: StyleBox = null, ink := Color(0, 0, 0, 0),
			font: Font = null, cx := -1.0) -> float:
		placed.append([y, font_px, outline_px, chip_box, cx])
		return 20.0

## The session's status line goes just under the resource bar (here: no colony HUD, so the top), scaled to the UI;
## the toast starts under its strip; placing happens on follow only, never per frame; single player has no strip.
func scene_test_hud_session_line_under_bar(t) -> void:
	_done()
	# under its own parent: the toast steers clear of sibling screens / menus, and earlier tests' nodes under t.root
	# (freed at frame end) must not count as open windows here (suite run 1: the toast stayed hidden at y 0)
	var holder := Node.new()
	t.root.add_child(holder)
	var hud = Hud.new()
	holder.add_child(hud)
	var k: int = GameTheme.ui_scale
	var s := FakeLineSession.new()
	s.list = _three().list
	hud.bind_session(s)
	t.check(not s.placed.is_empty(), "following a session places its line")
	var last: Array = s.placed[s.placed.size() - 1]
	# v0.2.3 polish3: the line is one of the HUD's chips now, in the theme's tooltip font size (8 * k without one)
	var th: Theme = GameTheme.get_theme()
	var want_fs: int = th.get_font_size(&"font_size", &"TooltipLabel") if th != null \
		and th.has_font_size(&"font_size", &"TooltipLabel") else 8 * k
	t.check(is_equal_approx(float(last[0]), 2.0 * k) and int(last[1]) == want_fs and int(last[2]) == 0,
		"line under the bar, scaled, no outline: %s" % [last])
	t.check(is_equal_approx(hud._bars().x, 2.0 * k + 20.0), "the strip counts as top HUD: %s" % hud._bars().x)
	var n := s.placed.size()
	for i in 30:
		hud.set_status("1x")
	t.check(s.placed.size() == n, "no per-frame placing: %d -> %d" % [n, s.placed.size()])
	hud.toast("Hosting. Invite code ABCD-1234 (copied)")
	t.check(hud.toast_box.position.y >= 2.0 * k + 20.0, "toast under the line: %s" % hud.toast_box.position.y)
	hud.bind_session(null)
	t.check(is_equal_approx(hud._bars().x, 0.0), "single player: no strip: %s" % hud._bars().x)
	holder.queue_free()
	_done()

## simp-a 7: the Hosting line sat on the letter dialog's "Write a letter" title. It moves beside an open window on
## the same row (left first, then right), else under it; untouched when nothing is hit.
func test_hud_session_line_dodges_windows(t) -> void:
	var r := Rect2(500, 40, 280, 20)
	var win := Rect2(400, 30, 480, 400)
	var got: Rect2 = Hud.dodge_windows(r, [win], 1280.0, 1.0)
	t.check(got.end.x <= win.position.x and is_equal_approx(got.position.y, 40.0), "left of the window, same row: %s" % got)
	var wide := Rect2(100, 30, 900, 400)
	got = Hud.dodge_windows(r, [wide], 1280.0, 1.0)
	t.check(got.position.x >= wide.end.x and got.end.x <= 1276.0, "no room on the left: right of it: %s" % got)
	var full := Rect2(20, 30, 1240, 400)
	got = Hud.dodge_windows(r, [full], 1280.0, 1.0)
	t.check(got.position.y >= full.end.y and is_equal_approx(got.position.x, 500.0), "no room either side: under it: %s" % got)
	t.check(Hud.dodge_windows(r, [Rect2(0, 300, 200, 200), Rect2()], 1280.0, 1.0) == r, "nothing hit: the line stays")

## The HUD follows only shown windows; the "You are" card is up from its notice till it is gone.
func scene_test_hud_windows_and_colour_card(t) -> void:
	_done()
	var hud = Hud.new()
	t.root.add_child(hud)
	var p := PanelContainer.new()
	t.root.add_child(p)
	p.position = Vector2(300, 50)
	p.size = Vector2(200, 100)
	hud.add_window(p)
	hud.add_window(p)
	t.check(hud._windows.size() == 1, "a window is followed once")
	t.check(hud.window_rects() == [Rect2(300, 50, 200, 100)], "a shown window counts: %s" % [hud.window_rects()])
	p.visible = false
	t.check(hud.window_rects().is_empty(), "a hidden window does not")
	hud._sess_id = 7
	hud._show_you_are([_p(1, "Ana", "", true, true)])
	t.check(hud.colour_card_up(), "the You are card is up: %s" % hud.notice_text)
	hud.notice("Stage 3 reached")
	t.check(not hud.colour_card_up(), "another notice is not the colour card")
	p.queue_free()
	hud.queue_free()
	_done()

## The Esc menu: "Paused" in single player; "Menu" + a line saying the world keeps running in multiplayer.
func scene_test_hud_menu_title_sp_mp(t) -> void:
	_done()
	var hud = Hud.new()
	t.root.add_child(hud)
	hud.open_menu()
	t.check(hud.menu_title.text == "Paused" and not hud._menu_note.visible, "single player: Paused: %s" % hud.menu_title.text)
	var sp_size: Vector2 = hud.panel.get_combined_minimum_size()
	hud.close_menu()
	hud.bind_session(_three())
	hud.open_menu()
	t.check(hud.menu_title.text == "Menu" and hud._menu_note.visible, "multiplayer: Menu: %s" % hud.menu_title.text)
	t.check(hud._menu_note.text == "The world keeps running in multiplayer.", "note: %s" % hud._menu_note.text)
	# the note wraps to the buttons' width: never a wider panel; and the menu still fits a 720 px screen with
	# the top and bottom bars. (Not against _view(): the headless window is 64x64, suite run 1.)
	var mp_size: Vector2 = hud.panel.get_combined_minimum_size()
	t.check(mp_size.x <= sp_size.x + 0.5, "the note does not widen the menu: %s -> %s" % [sp_size, mp_size])
	t.check(mp_size.y <= 720.0 * 0.6, "menu fits a 720 px screen with the bars: %s (scale %s)" % [mp_size, GameTheme.ui_scale])
	hud.close_menu()
	hud.bind_session(null)
	hud.open_menu()
	t.check(hud.menu_title.text == "Paused" and not hud._menu_note.visible, "back to single player: Paused")
	hud.queue_free()
	_done()

## A guest's HUD can follow the session before the welcome: the first roster is who is already here, not news.
func scene_test_hud_first_roster_no_toast(t) -> void:
	_done()
	var hud = Hud.new()
	t.root.add_child(hud)
	var s := FakeSession.new()
	s.role = "client"
	s.my_pid = 1
	hud.bind_session(s)
	s.list = [_p(0, "Owen", "", true, false, true), _p(1, "Mia", "", true, true), _p(2, "Leo", "", true)]
	s.roster_changed.emit()
	t.check(hud._toast == "", "first roster: no 'Owen joined, Leo joined' toast: %s" % hud._toast)
	s.list.append(_p(3, "Ana", "", true))
	s.roster_changed.emit()
	t.check(hud._toast == "Ana joined", "a real join still toasts: %s" % hud._toast)
	hud.queue_free()
	_done()
