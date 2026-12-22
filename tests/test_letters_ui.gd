extends RefCounted
## Letters UI (lane letters-ui): the write dialog, the mailbox (L), the arrival toast + badge, the Players panel's
## "Write letter" button and the bottom-left system lines. A fake sim / host / session around a real sim/letters.gd.

const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Hud = preload("res://ui/hud.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")
const WriteDialog = preload("res://ui/letters/write_dialog.gd")
const Mailbox = preload("res://ui/letters/mailbox.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SysLines = preload("res://ui/letters/sys_lines.gd")
const CourierRoute = preload("res://sim/courier_route.gd")

class FakeColony extends RefCounted:
	var stock: Array = []
	var stock_reserved: Array = []
	var agents: Array = []
	var home := Vector2i.ZERO
	var cit = null
	func _init(h: Vector2i, people: int) -> void:
		home = h
		stock.resize(Defs.RES_NAMES.size())
		stock.fill(0)
		stock_reserved.resize(Defs.RES_NAMES.size())
		stock_reserved.fill(0)
		for i in people:
			agents.append({"b": 0})      # idle

class FakePlayer extends RefCounted:
	var name := ""
	var color := 0
	var defeated := false
	var colony = null

class FakeSim extends RefCounted:
	var tick := 9000
	var players: Array = []
	var letters = null
	func player(pid: int):
		return players[pid] if pid >= 0 and pid < players.size() else null

class FakeHost extends Node:
	var sim = null
	var me := 0
	var hud = null
	var sent: Array = []
	func _enq(c: Dictionary) -> void:
		sent.append(c)

class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	signal sys_line(line: Dictionary)
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var list: Array = []
	var sys_lines: Array = []
	func players_info() -> Array:
		return list.duplicate(true)

## A stand-in CourierRoute.Job: done after `finish_after` steps with `result` as its keys (empty = no land route).
class StubJob extends RefCounted:
	var done := false
	var keys := PackedInt32Array()
	var result := PackedInt32Array()
	var finish_after := 1
	var steps := 0
	var reason := CourierRoute.R_NONE   # the real Job's failure reason (read only when result is empty)
	func step(_budget_usec: int) -> bool:
		steps += 1
		if steps >= finish_after:
			done = true
			keys = result
		return done

## Three tiles east from (x, y): encodes to "00".
static func _keys_east(h: Vector2i) -> PackedInt32Array:
	var k0: int = h.y * Defs.WORLD_W + h.x
	return PackedInt32Array([k0, k0 + 1, k0 + 2])

static func _p(pid: int, nm: String, on: bool, me := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": "", "color": pid, "online": on, "host": pid == 0, "me": me, "banned": false,
		"ping": -1, "late": false}

## Owen (me, pid 0, 5 colonists, 40 logs), Mia (pid 1), Leo (pid 2).
static func _sim() -> FakeSim:
	var s := FakeSim.new()
	var names := ["Owen", "Mia", "Leo"]
	for i in 3:
		var p := FakePlayer.new()
		p.name = names[i]
		p.color = i
		p.colony = FakeColony.new(Vector2i(10 + 40 * i, 10), 5)
		s.players.append(p)
	s.players[0].colony.stock[Defs.res_index("logs")] = 40
	return s

static func _session() -> FakeSession:
	var s := FakeSession.new()
	s.list = [_p(0, "Owen", true, true), _p(1, "Mia", true), _p(2, "Leo", false)]
	return s

static func _letter(lt, id: int, from: int, to: int, text: String, sent: int, read := false, state := "delivered") -> Dictionary:
	var l := {"id": id, "from": from, "to": to, "text": text, "res": -1, "n": 0, "got": -1, "sent": sent,
		"state": state, "at": sent + 300, "read": read}
	lt.letters.append(l)
	lt.version += 1
	return l

static func _done() -> void:
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()
	LettersView.stand_in = null

# --- Pure --------------------------------------------------------------------------------------------------------

func test_checks_and_text(t) -> void:
	var s := _sim()
	t.check(LettersView.check(s, 0, 1, "hello", "", 0) == "", "a plain letter can go")
	t.check(LettersView.check(s, 0, 1, "  \n ", "", 0) == "Write something first.", "empty text")
	t.check(LettersView.check(s, 0, 0, "hi", "", 0) == "Pick who the letter is for.", "not to myself")
	s.players[0].colony.agents = [0]
	t.check(LettersView.check(s, 0, 1, "hi", "", 0).begins_with("Your last colonist"), "last colonist stays home")
	s.players[0].colony.agents = [0, 1, 2]
	t.check(LettersView.check(s, 0, 1, "hi", "logs", 41).begins_with("A courier carries at most"), "gift cap")
	var why := LettersView.check(s, 0, 1, "hi", "stone", 3)
	t.check(why.begins_with("Not enough") and why.ends_with("0 free in the public store."), "not enough stock: %s" % why)
	t.check(LettersView.check(s, 0, 1, "hi", "logs", 12) == "", "a gift in stock can go")
	t.check(LettersView.check(s, 0, 1, "  \n ", "logs", 5) == "", "C3: a gift with no text can go")
	t.check(LettersView.check(s, 0, 1, "", "logs", 0) == "Write something first.", "C3: no text and no gift amount")
	t.check(LettersView.check(s, 0, 1, "", "", 0) == "Write something first.", "C3: neither")
	t.check(LettersView.card_text({"text": "", "res": 0, "n": 3}, false, "Mia") == "A gift from Mia", "gift-only inbox text")
	t.check(LettersView.card_text({"text": "", "res": 0, "n": 3}, true, "Mia") == "A gift to Mia", "gift-only sent text")
	t.check(LettersView.card_text({"text": "hi"}, false, "Mia") == "hi", "a letter's own text")
	t.check(LettersView.gift_max(s.players[0].colony, "logs") == Letters.GIFT_CAP, "gift max = the cap")
	var lt = Letters.new()
	for i in Letters.MAX_OUT:
		_letter(lt, i + 1, 0, 1, "x", 100, false, "road")
	s.letters = lt
	if lt.has_method(&"out_count") and lt.out_count(0) >= Letters.MAX_OUT:
		t.check(LettersView.check(s, 0, 1, "hi", "", 0).begins_with("All 3 couriers"), "3 couriers out")
	s.players[1].defeated = true
	t.check(LettersView.recipients(s, 0) == [2], "recipients: others, not defeated: %s" % str(LettersView.recipients(s, 0)))
	t.check(LettersView.travel_text(LettersView.travel_secs(10)) == "under a minute", "short trip")
	t.check(LettersView.travel_text(LettersView.travel_secs(200)).begins_with("about "), "long trip: %s" % LettersView.travel_text(LettersView.travel_secs(200)))

## Lane fs-int (item i): the UI's road time is the sim's own courier clock (Letters.cum_of) over the same path, wet
## steps and diagonals included, so the promised minutes are the minutes the colonist really walks.
func test_route_time_matches_the_courier_clock(t) -> void:
	var w := Defs.WORLD_W
	var k0 := 50 * w + 40
	var path := PackedInt32Array([k0, k0 + 1, k0 + 1 + w, k0 + 2 + w, k0 + 3 + 2 * w, k0 + 3 + 3 * w])
	var wet := PackedByteArray([0, 0, 1, 1, 0, 0])
	var lt = Letters.new()
	var dry: PackedInt32Array = lt.cum_of({"id": 1, "path": path})
	var swim: PackedInt32Array = lt.cum_of({"id": 2, "path": path, "wet": wet})
	t.check(is_equal_approx(LettersView.path_secs(path), float(dry[dry.size() - 1]) / 30.0),
		"dry: %.2f s vs the courier's %d ticks" % [LettersView.path_secs(path), dry[dry.size() - 1]])
	t.check(is_equal_approx(LettersView.path_secs(path, wet), float(swim[swim.size() - 1]) / 30.0),
		"wet: %.2f s vs the courier's %d ticks" % [LettersView.path_secs(path, wet), swim[swim.size() - 1]])
	t.check(LettersView.path_secs(path, wet) > LettersView.path_secs(path), "swimming is slower")
	t.check(LettersView.road_state_text(600.0) == "On the way: a colonist carries it, about 10 min walk", LettersView.road_state_text(600.0))
	t.check(LettersView.foot_eta_text("Mia", 600.0) == "A colonist carries it to Mia: about 10 min (estimate).", LettersView.foot_eta_text("Mia", 600.0))

func test_single_player_off(t) -> void:
	t.check(not LettersView.mp_on(null, 0), "no session = letters off")
	t.check(LettersView.letters_of(null) == null and LettersView.letters_of(FakeSim.new()) == null, "no letters yet = null")

# --- Scene -------------------------------------------------------------------------------------------------------

func scene_test_focus_guard(t) -> void:
	_done()
	var vp: Viewport = t.root.get_viewport()
	var box := Control.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	t.root.add_child(box)
	var le := LineEdit.new()
	box.add_child(le)
	var te := TextEdit.new()
	box.add_child(te)
	var b := Button.new()
	box.add_child(b)
	b.grab_focus()
	t.check(not LettersView.typing(vp), "a focused button: not typing")
	le.grab_focus()
	t.check(LettersView.typing(vp), "a focused LineEdit = typing (L does nothing)")
	te.grab_focus()
	t.check(LettersView.typing(vp), "a focused TextEdit = typing (L does nothing)")
	b.grab_focus()
	t.check(not LettersView.typing(vp), "focus back on a button: not typing")
	le.release_focus()
	te.release_focus()
	b.release_focus()
	box.queue_free()
	# the write dialog swallows every key (L in the text box never closes or opens anything)
	var ui = LettersUI.new()
	t.root.add_child(ui)
	var host := FakeHost.new()
	host.sim = _sim()
	t.root.add_child(host)
	ui.attach(host, _session())
	ui.toggle_mailbox()
	t.check(ui.desk.is_open() and not ui.mailbox.is_open(), "L opens the desk, at the players")
	ui.desk.tab_letters.pressed.emit()
	t.check(ui.mailbox.is_open(), "its Letters tab shows the mailbox")
	ui.open_write(1)
	t.check(ui.write_dialog.is_open() and ui.desk.is_open(), "write opens over the desk")
	t.check(ui.key(KEY_L) and ui.write_dialog.is_open() and ui.desk.is_open(), "L while writing is swallowed, both stay")
	t.check(ui.escape() and not ui.write_dialog.is_open() and ui.desk.is_open(), "Esc closes the write dialog first")
	t.check(ui.escape() and not ui.is_open(), "Esc again closes the desk")
	ui.toggle_mailbox()
	t.check(ui.key(KEY_L) and not ui.desk.is_open() and not ui.mailbox.is_open(), "L closes the open desk")
	ui.detach()
	ui.queue_free()
	host.queue_free()
	_done()

func scene_test_single_player_hidden(t) -> void:
	_done()
	var ui = LettersUI.new()
	t.root.add_child(ui)
	t.check(not ui.is_on(), "not attached (single player): off")
	ui.toggle_mailbox()
	ui.open_write(1)
	t.check(not ui.is_open(), "off: L and Write do nothing")
	t.check(not ui.is_processing(), "off: no per-frame work")
	t.check(not ui.write_dialog.is_processing() and not ui.sys_lines.is_processing(), "off: the dialog and lines idle too")
	t.check(not ui.button.visible and ui.button.get_parent() == null, "off: no HUD button")
	var hud = Hud.new()
	t.root.add_child(hud)
	hud.set_status("1x")
	hud.set_letters_button(ui.button)
	t.check(not ui.button.visible, "no session on the HUD: the Letters button stays hidden")
	var s := _session()
	hud.bind_session(s)
	hud.set_status("1x")
	t.check(ui.button.visible, "multiplayer: the Letters button shows with the chip")
	t.check(ui.button.position.x + ui.button.size.x <= hud.players_chip.position.x + 0.5, "it sits left of the chip")
	hud.set_letters_button(null)
	t.check(not ui.button.visible and ui.button.get_parent() == null, "detached: the HUD drops it")
	# players panel without a row of mine (a spectator / no seat): no Write letter anywhere
	var p = PlayersPanel.new()
	t.root.add_child(p)
	var s2 := _session()
	s2.list[0].me = false
	p.open(s2)
	var any := false
	for k in p.buttons.keys():
		any = any or String(k).begins_with("letter_")
	t.check(not any, "no row of mine: no Write letter buttons")
	p.close()
	p.queue_free()
	hud.queue_free()
	ui.queue_free()
	_done()

func scene_test_inbox_order_and_read(t) -> void:
	_done()
	var s := _sim()
	var lt = Letters.new()
	LettersView.stand_in = lt
	_letter(lt, 1, 1, 0, "old and read", 100, true)
	_letter(lt, 2, 2, 0, "older unread", 200)
	_letter(lt, 3, 1, 0, "newest unread", 300)
	_letter(lt, 4, 0, 1, "mine to Mia", 250, false, "road")
	_letter(lt, 5, 1, 2, "not mine", 260)
	var sent: Array = []
	var mb = Mailbox.new()
	t.root.add_child(mb)
	mb.open(s, 0, LettersView.roster_map(_session().list), func(c): sent.append(c))
	var ids: Array = []
	for l in mb.cards:
		ids.append(int(l.id))
	t.check(ids == [3, 2, 1], "inbox: unread newest first, then read: %s" % str(ids))
	t.check(mb.list.get_node_or_null("Letter_3") != null or mb.list.find_child("Letter_3", true, false) != null, "a card per letter")
	t.check(sent.size() == 1 and String(sent[0].type) == "letter_read", "opening sends one batched letter_read: %s" % str(sent))
	if sent.size() == 1:
		var r: Array = sent[0].ids
		r.sort()
		t.check(r == [2, 3], "it names both unread letters: %s" % str(r))
	t.check(mb.read_sent == 1, "one read command")
	var b0: int = mb.builds
	mb.show_tab("sent")
	ids = []
	for l in mb.cards:
		ids.append(int(l.id))
	t.check(ids == [4], "sent tab: my letters only: %s" % str(ids))
	t.check(mb.builds == b0 + 1, "a tab switch rebuilds once")
	t.check(sent.size() == 1, "the Sent tab sends no read command")
	mb.close()
	mb.queue_free()
	_done()

func scene_test_badge_and_toast(t) -> void:
	_done()
	var s := _sim()
	var host := FakeHost.new()
	host.sim = s
	t.root.add_child(host)
	var hud = Hud.new()
	t.root.add_child(hud)
	host.hud = hud
	var ui = LettersUI.new()
	t.root.add_child(ui)
	# no letters yet when we join: the first letter is news
	ui.attach(host, _session())
	t.check(ui.unread == 0 and ui.toasts == 0, "nothing yet")
	var lt = Letters.new()
	LettersView.stand_in = lt
	_letter(lt, 1, 1, 0, "first", 100)
	ui._check()
	t.check(ui.unread == 1 and ui.toasts == 1, "the first letter toasts: unread %d toasts %d" % [ui.unread, ui.toasts])
	t.check(ui.last_toast == "A letter from Mia arrived (L to read)", "toast: %s" % ui.last_toast)
	t.check(ui.button.badge.visible and ui.button.badge_label.text == "1", "badge 1")
	t.check(ui.chimes == 1, "one chime")
	ui._check()
	t.check(ui.toasts == 1, "no change, no new toast")
	_letter(lt, 2, 2, 0, "second", 200)
	_letter(lt, 3, 1, 0, "third", 210)
	_letter(lt, 4, 0, 1, "mine", 220, false, "road")
	ui._check()
	t.check(ui.unread == 3 and ui.button.badge_label.text == "3", "badge 3: %d" % ui.unread)
	t.check(ui.toasts == 2 and ui.last_toast == "2 letters arrived (L to read)", "two at once: %s" % ui.last_toast)
	for l in lt.letters:
		l.read = true
	lt.version += 1
	ui._check()
	t.check(ui.unread == 0 and not ui.button.badge.visible, "all read: no badge")
	t.check(ui.toasts == 2, "reading never toasts")
	# a load / join (a new sim) with unread letters waiting: badge, no toast
	_letter(lt, 5, 1, 0, "waiting", 300)
	var s2 := _sim()
	host.sim = s2
	ui._check()
	t.check(ui.unread == 1 and ui.toasts == 2, "a new world's waiting letters: badge %d, no toast (%d)" % [ui.unread, ui.toasts])
	# re-attach (someone joined) keeps quiet too
	ui.attach(host, _session())
	t.check(ui.toasts == 2, "re-attach: no toast")
	ui.detach()
	t.check(not ui.is_on() and ui.unread == 0, "detach clears")
	ui.queue_free()
	hud.queue_free()
	host.queue_free()
	_done()

func scene_test_send_cleans(t) -> void:
	_done()
	var s := _sim()
	var sent: Array = []
	var wd = WriteDialog.new()
	t.root.add_child(wd)
	wd.open(s, 0, 2, LettersView.roster_map(_session().list), func(c): sent.append(c))
	t.check(wd.to == 2, "To prefilled: %d" % wd.to)
	t.check(wd.reason() == "Write something first.", "empty: %s" % wd.reason())
	wd.body.text = "  Hello\n\nthere   friend  "
	wd._on_text()
	t.check(wd.reason() == "", "ready: %s" % wd.reason())
	wd.pick_gift("logs")
	wd.set_amount(12)
	t.check(wd.amount == 12 and wd.reason() == "", "a gift of 12 logs: %d %s" % [wd.amount, wd.reason()])
	wd.set_amount(99)
	t.check(wd.amount == Letters.GIFT_CAP, "amount clamps to the cap: %d" % wd.amount)
	wd.set_amount(12)
	wd.body.text = "x".repeat(400)
	wd._on_text()
	t.check(wd.body.text.length() == Letters.MAX_TEXT, "text stops at 280: %d" % wd.body.text.length())
	wd.body.text = "  Hello\n\nthere   friend  "
	wd._on_text()
	wd.job_fn = func(_w, a: Vector2i, _b: Vector2i):
		var j := StubJob.new()
		j.result = _keys_east(a)
		return j
	wd.send()
	t.check(sent.size() == 0 and wd.is_routing(), "Send finds the road first")
	wd._process(0.0)
	t.check(sent.size() == 1, "one command")
	if sent.size() == 1:
		var c: Dictionary = sent[0]
		t.check(String(c.get("route", "")) == "00", "the route rides on the letter: %s" % str(c.get("route", "")))
		t.check(String(c.type) == "letter" and int(c.to) == 2, "a letter to Leo: %s" % str(c))
		t.check(String(c.text) == Letters.clean("  Hello\n\nthere   friend  "), "text cleaned: %s" % c.text)
		t.check(String(c.res) == "logs" and int(c.n) == 12, "gift: %s %d" % [c.res, int(c.n)])
		t.check(int(c.tick) == s.tick, "at the sim tick")
	t.check(not wd.is_open(), "sending closes the dialog")
	wd.open(s, 0, 1, {}, func(c): sent.append(c))
	wd.send()
	t.check(sent.size() == 1 and wd.is_open(), "an empty letter is never sent")
	wd.close()
	wd.queue_free()
	_done()

func scene_test_button_on_others_rows(t) -> void:
	_done()
	var host := FakeHost.new()
	host.sim = _sim()
	t.root.add_child(host)
	var ui = LettersUI.new()
	t.root.add_child(ui)
	var s := _session()
	ui.attach(host, s)
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.buttons.has("letter_1") and p.buttons.has("letter_2"), "Write letter on Mia's and Leo's rows")
	t.check(not p.buttons.has("letter_0"), "none on my own row")
	t.check(p.rows[0].has_node("LetterSlot") and not p.rows[0].has_node("Letter"), "my row keeps an empty slot")
	t.check(String(p.buttons["letter_1"].text) == "Letter", "label: %s" % p.buttons["letter_1"].text)
	var got: Array = []
	p.write_letter.connect(func(pid): got.append(pid))
	p.buttons["letter_2"].pressed.emit()
	t.check(got == [2], "the button says who: %s" % str(got))
	t.check(ui.write_dialog.is_open() and ui.write_dialog.to == 2, "and opens the write dialog to Leo")
	t.check(not p.is_open(), "the Players panel closes under it")
	ui.detach()
	p.queue_free()
	ui.queue_free()
	host.queue_free()
	_done()

## lane letters-int: the system lines never cover the goal column or any other HUD panel. HUD-shaped rects at each
## size (the goal column filling the left side down to the bottom, as in the 1280x720 letters shot; the clock card;
## the bottom cluster and the menu bar in the middle; the minimap at the right; a bottom-left selection card).
const SYS_SIZES := [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(2560, 1440)]

static func _hud_like(vp: Vector2, k: float, goals: bool, card: bool) -> Array:
	var out: Array = [Rect2(4 * k, 4 * k, 136 * k, 41 * k),                                     # clock card
		Rect2(vp.x * 0.5 - 130 * k, vp.y - 74 * k, 260 * k, 18 * k),                            # hero bars + pack
		Rect2(vp.x * 0.5 - 116 * k, vp.y - 37 * k, 232 * k, 34 * k),                            # menu bar
		Rect2(vp.x - 108 * k, 17 * k, 105 * k, 78 * k)]                                         # minimap
	if goals:
		out.append(Rect2(6 * k, 50 * k, 164 * k, vp.y - 53 * k))                               # the goal column
	if card:
		out.append(Rect2(6 * k, vp.y - 90 * k, 150 * k, 86 * k))                               # selection card
	return out

func test_sys_lines_keep_off_the_hud(t) -> void:
	for vp: Vector2 in SYS_SIZES:
		var k := float(GameTheme.scale_for(vp))
		for n in [1, 3, 5]:
			var sz := Vector2(160 * k, n * 20 * k)
			for goals in [false, true]:
				for card in [false, true]:
					var rects := _hud_like(vp, k, goals, card)
					var at := SysLines.spot(vp, sz, k, rects)
					var b := Rect2(at, sz)
					var what := "%s n=%d goals=%s card=%s box=%s" % [vp, n, goals, card, b]
					t.check(not SysLines._meets(b, rects), "no HUD panel covered: " + what)
					t.check(b.position.x >= 0.0 and b.position.y >= 0.0 and b.end.x <= vp.x and b.end.y <= vp.y, "on screen: " + what)
					t.check(b.position.y >= vp.y * 0.4, "still in the lower part: " + what)
					if not goals and not card:
						t.check(is_equal_approx(b.position.x, 6 * k) and is_equal_approx(b.end.y, vp.y - 6 * k),
							"nothing there: bottom-left as before: " + what)
					if goals:
						t.check(b.position.x >= 170 * k, "right of the goal column: " + what)
	# a tiny window where nothing fits: still somewhere (bottom-left, climbing), never an error
	var tiny := SysLines.spot(Vector2(320, 200), Vector2(300, 150), 1.0, _hud_like(Vector2(320, 200), 1.0, true, true))
	t.check(tiny != Vector2.INF, "tiny window: a spot")

## The controller hands the lines the real HUD's rects (hud_rects_of): the goal column while shown, never while hidden.
class FakeGoals extends Node:
	var shown := "strip"
	var placed := Rect2(8, 60, 200, 652)

class FakeMain extends Node:
	var hud_survival = null
	var hud_colony = null
	var squad_chips = null

func scene_test_sys_lines_follow_goal_cards(t) -> void:
	_done()
	var m := FakeMain.new()
	var g := FakeGoals.new()
	g.name = "GoalCards"
	m.add_child(g)
	t.root.add_child(m)
	var rects: Array = LettersUI.hud_rects_of(m)
	t.check(rects.size() == 1 and rects[0] == g.placed, "the goal column is a rect to keep off: %s" % [rects])
	g.shown = ""
	t.check(LettersUI.hud_rects_of(m).is_empty(), "hidden goal cards: nothing to keep off")
	g.shown = "strip"
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var sl = SysLines.new()
	sv.add_child(sl)
	sl._now_override = 50000
	sl.keep_clear = func(): return LettersUI.hud_rects_of(m)
	var s := _session()
	sl.bind(s)
	for i in 3:
		s.sys_line.emit({"text": "Line %d" % i, "pid": 1, "color": 1, "ms": 50000})
	t.check(sl.placed.has_area() and not sl.placed.intersects(g.placed), "lines beside the goal column: %s vs %s" % [sl.placed, g.placed])
	g.shown = ""
	sl._process(0.0)
	t.check(is_equal_approx(sl.placed.position.x, 6.0 * GameTheme.ui_scale), "goal cards gone: back to bottom-left: %s" % [sl.placed])
	sl.bind(null)
	sl.queue_free()
	sv.queue_free()
	m.queue_free()
	_done()

func scene_test_sys_lines(t) -> void:
	_done()
	var sl = SysLines.new()
	t.root.add_child(sl)
	var s := _session()
	sl._now_override = 50000
	s.sys_lines = [{"text": "Mia joined", "pid": 1, "color": 1, "ms": 45000}, {"text": "Leo left", "pid": 2, "color": 2, "ms": 1000}]
	sl.bind(s)
	t.check(sl.shown.size() == 1, "backlog: only lines younger than 10 s: %d" % sl.shown.size())
	s.sys_line.emit({"text": "Leo joined", "pid": 2, "color": 2, "ms": 50000})
	t.check(sl.shown.size() == 2, "a new line shows")
	var up := [true]
	sl.covered = func(): return bool(up[0])
	s.sys_line.emit({"text": "Mia sent a letter", "pid": 1, "color": 1, "ms": 50000})
	t.check(not sl.root.visible, "a full screen is open: the lines hide")
	up[0] = false
	sl._process(0.0)
	t.check(sl.root.visible and sl.shown.size() == 3, "it closes: they come back")
	sl.covered = Callable()
	sl._now_override = 50000 + SysLines.SHOW_MS + 10
	sl._process(0.0)
	t.check(sl.shown.is_empty() and not sl.is_processing(), "faded out, then no per-frame work")
	sl.bind(null)
	s.sys_line.emit({"text": "Ana joined", "pid": 3, "color": 3, "ms": 60000})
	t.check(sl.shown.is_empty(), "unbound: nothing")
	sl.queue_free()
	_done()

func scene_test_send_enabled_rules(t) -> void:
	_done()
	var s := _sim()
	var wd = WriteDialog.new()
	t.root.add_child(wd)
	wd.open(s, 0, 1, LettersView.roster_map(_session().list), func(_c): pass)
	t.check(wd.send_btn.disabled and wd.reason_label.text == "Write something first.", "neither text nor gift: Send off")
	wd.body.text = "hello"
	wd._on_text()
	t.check(not wd.send_btn.disabled, "text only: Send on")
	wd.body.text = "   "
	wd._on_text()
	wd.pick_gift("logs")
	t.check(wd.amount >= 1 and not wd.send_btn.disabled, "gift only: Send on (%d logs)" % wd.amount)
	t.check(wd.gift_pick.selected >= 1, "the dropdown shows the picked gift")
	wd.pick_gift("")
	t.check(wd.send_btn.disabled, "the gift taken off again: Send off")
	wd.close()
	wd.queue_free()
	_done()

func scene_test_route_job(t) -> void:
	_done()
	var s := _sim()
	var sent: Array = []
	var args: Array = []
	var stubs: Array = []
	var want_keys := [true]          # false = the next stub finds no land route
	var wd = WriteDialog.new()
	t.root.add_child(wd)
	t.check(not wd.is_processing(), "idle dialog: no per-frame work")
	wd.job_fn = func(_w, a: Vector2i, b: Vector2i):
		args.append([a, b])
		var j := StubJob.new()
		j.finish_after = 3
		j.result = _keys_east(a) if bool(want_keys[0]) else PackedInt32Array()
		stubs.append(j)
		return j
	var roster := LettersView.roster_map(_session().list)
	wd.open(s, 0, 2, roster, func(c): sent.append(c))
	wd.body.text = "Wolves on the ridge."
	wd._on_text()
	wd.send()
	t.check(wd.is_routing() and wd.is_processing(), "Send starts a Job and turns processing on")
	t.check(args.size() == 1 and args[0] == [Vector2i(10, 10), Vector2i(90, 10)], "from my home to theirs: %s" % str(args))
	# lane simp-a (review item 7): the walk and its time, not "Finding a road..."; the time is the travel line's own
	var eta := LettersView.travel_text(LettersView.travel_secs(LettersView.home_dist(s, 0, 2)))
	# lane fs-fix-ui (play-1216b R5): Send closes the dialog at once and the toast says the colonist is on the way
	# (it was a greyed Send for ~21 s); the road is found in the background
	t.check(not wd.is_open() and wd.last_set_off == "A colonist is walking your letter to Leo's colony: %s." % eta,
		"closed on Send, toast: '%s'" % wd.last_set_off)
	wd.send()
	t.check(wd.jobs == 1, "a second Send while routing starts nothing")
	wd._process(0.0)
	wd._process(0.0)
	t.check(sent.is_empty() and wd.is_routing(), "two steps: still looking")
	wd._process(0.0)
	t.check(sent.size() == 1 and not wd.is_routing() and not wd.is_processing(), "found: one letter, processing off")
	if sent.size() == 1:
		var c: Dictionary = sent[0]
		t.check(String(c.get("route", "")) == "00" and String(c.text) == "Wolves on the ridge.", "route + text: %s" % str(c))
	t.check(not wd.is_open(), "sent: the dialog closes")
	# lane fs-int (item i): the promise after Send is the found road's real time, and a colonist carries it
	var want_set := LettersView.set_off_text("Leo", LettersView.route_secs(s.get("world"), _keys_east(Vector2i(10, 10))))
	t.check(wd.last_set_off == want_set and want_set.begins_with("A colonist set off with your letter to Leo's colony: "),
		"set-off line: '%s' want '%s'" % [wd.last_set_off, want_set])
	# no land route: the inline error, nothing sent, Send stays off
	want_keys[0] = false
	wd.open(s, 0, 2, roster, func(c): sent.append(c))
	wd.body.text = "Hello?"
	wd._on_text()
	wd.send()
	for i in 3:
		wd._process(0.0)
	t.check(sent.size() == 1 and wd.is_open() and not wd.is_routing(), "no route: nothing sent, the dialog comes back")
	t.check(wd.body.text == "Hello?" and wd.to == 2, "with the letter as written: '%s' to %d" % [wd.body.text, wd.to])
	t.check(wd.reason_label.text == "No land route to Leo's colony.", "error: %s" % wd.reason_label.text)
	t.check(wd.send_btn.disabled and not wd.is_processing(), "Send off, processing off")
	wd.send()
	t.check(wd.jobs == 2, "Send after the error starts nothing")
	wd.pick_to(1)
	t.check(wd.reason_label.text == "" and not wd.send_btn.disabled, "another recipient clears it: %s" % wd.reason_label.text)
	# the Job is dropped on close
	want_keys[0] = true
	wd.send()
	t.check(wd.is_routing() and not wd.is_open(), "routing to Mia, the dialog closed")
	wd.close()
	t.check(wd.is_routing(), "Esc / close after Send leaves the letter on its way")
	wd.cancel()
	t.check(not wd.is_routing() and not wd.is_processing(), "cancel (the session ended) drops the Job")
	for i in 4:
		wd._process(0.0)
	t.check(sent.size() == 1, "a dropped Job never sends")
	# a gift on its own
	wd.open(s, 0, 1, roster, func(c): sent.append(c))
	wd.pick_gift("logs")
	wd.set_amount(5)
	wd.send()
	for i in 3:
		wd._process(0.0)
	t.check(sent.size() == 2, "a gift-only letter goes")
	if sent.size() == 2:
		var g: Dictionary = sent[1]
		t.check(String(g.text) == "" and String(g.res) == "logs" and int(g.n) == 5 and String(g.get("route", "")) != "",
			"empty text, 5 logs, a route: %s" % str(g))
	wd.queue_free()
	# detach (the session ended) drops a running Job too
	var host := FakeHost.new()
	host.sim = _sim()
	t.root.add_child(host)
	var ui = LettersUI.new()
	t.root.add_child(ui)
	ui.attach(host, _session())
	ui.open_write(1)
	ui.write_dialog.job_fn = func(_w, _a: Vector2i, _b: Vector2i):
		var j := StubJob.new()
		j.finish_after = 100
		return j
	ui.write_dialog.body.text = "hi"
	ui.write_dialog._on_text()
	ui.write_dialog.send()
	t.check(ui.write_dialog.is_routing(), "routing under the controller")
	ui.detach()
	t.check(not ui.write_dialog.is_routing() and not ui.write_dialog.is_processing(), "detach drops the Job")
	t.check(host.sent.is_empty(), "nothing sent")
	ui.queue_free()
	host.queue_free()
	_done()

## v0.21 courier: a failed road search hides the arrival line and the red why names the reason (water / far / none).
func scene_test_route_reasons(t) -> void:
	_done()
	var s := _sim()
	var sent: Array = []
	var why := [CourierRoute.R_WATER]
	var wd = WriteDialog.new()
	t.root.add_child(wd)
	wd.job_fn = func(_w, _a: Vector2i, _b: Vector2i):
		var j := StubJob.new()
		j.reason = int(why[0])
		return j
	var roster := LettersView.roster_map(_session().list)
	var want := {
		CourierRoute.R_WATER: "Too much open water between you and Leo. It needs a bridge or a boat.",
		CourierRoute.R_FAR: "Leo is too far for a courier.",
		CourierRoute.R_NONE: "No land route to Leo's colony.",
	}
	for r in [CourierRoute.R_WATER, CourierRoute.R_FAR, CourierRoute.R_NONE]:
		why[0] = r
		wd.open(s, 0, 2, roster, func(c): sent.append(c))
		wd.body.text = "Hello?"
		wd._on_text()
		t.check(wd.travel_label.visible and wd.travel_label.text.begins_with("A colonist carries it to Leo"),
			"before the search the arrival line shows: %s" % wd.travel_label.text)
		wd.send()
		wd._process(0.0)
		t.check(not wd.is_routing() and sent.is_empty(), "reason %d: nothing sent" % r)
		t.check(wd.reason_label.text == String(want[r]), "reason %d text: %s" % [r, wd.reason_label.text])
		t.check(not wd.travel_label.visible, "reason %d: no arrival time promised" % r)
		t.check(wd.send_btn.disabled, "reason %d: Send off" % r)
		wd.pick_to(1)
		t.check(wd.travel_label.visible and wd.reason_label.text == "", "another recipient: the arrival line is back")
		wd.close()
	# a stand-in Job with no reason field at all keeps the old wording
	wd.job_fn = func(_w, _a: Vector2i, _b: Vector2i):
		var j := BareJob.new()
		return j
	wd.open(s, 0, 2, roster, func(c): sent.append(c))
	wd.body.text = "Hello?"
	wd._on_text()
	wd.send()
	wd._process(0.0)
	t.check(wd.reason_label.text == "No land route to Leo's colony.", "no reason field: %s" % wd.reason_label.text)
	wd.close()
	t.check(LettersView.no_route_text("Mia") == "No land route to Mia's colony.", "default wording unchanged")
	wd.queue_free()
	_done()

## A Job-like object without `reason` (older stand-ins): fails at once with no keys.
class BareJob extends RefCounted:
	var done := false
	var keys := PackedInt32Array()
	func step(_budget_usec: int) -> bool:
		done = true
		return true

func scene_test_gift_only_display(t) -> void:
	_done()
	var s := _sim()
	var lt = Letters.new()
	LettersView.stand_in = lt
	var gl := _letter(lt, 1, 1, 0, "", 300)
	gl.res = Defs.res_index("logs")
	gl.n = 6
	gl.got = 6
	var gs := _letter(lt, 2, 0, 2, "", 310, false, "road")
	gs.res = Defs.res_index("stone")
	gs.n = 4
	var mb = Mailbox.new()
	t.root.add_child(mb)
	mb.open(s, 0, LettersView.roster_map(_session().list), func(_c): pass)
	var card: Node = mb.list.find_child("Letter_1", true, false)
	var txt: Label = card.find_child("Text", true, false) as Label if card != null else null
	t.check(txt != null and txt.text == "A gift from Mia", "inbox: %s" % (txt.text if txt != null else "no card"))
	var gift: Label = card.find_child("Gift", true, false) as Label if card != null else null
	t.check(gift != null and gift.text == "+ 6 logs", "and the gift line: %s" % (gift.text if gift != null else "none"))
	mb.show_tab("sent")
	card = mb.list.find_child("Letter_2", true, false)
	txt = card.find_child("Text", true, false) as Label if card != null else null
	t.check(txt != null and txt.text == "A gift to Leo", "sent: %s" % (txt.text if txt != null else "no card"))
	mb.close()
	mb.queue_free()
	gl.read = true                   # (the fake enq never marks it read) only the next one is news
	# the arrival toast
	var host := FakeHost.new()
	host.sim = s
	t.root.add_child(host)
	var ui = LettersUI.new()
	t.root.add_child(ui)
	LettersView.stand_in = null
	ui.attach(host, _session())
	LettersView.stand_in = lt
	var g2 := _letter(lt, 3, 2, 0, "", 400)
	g2.res = Defs.res_index("food")
	g2.n = 10
	ui._check()
	t.check(ui.last_toast == "A gift from Leo arrived (L to read)", "toast: %s" % ui.last_toast)
	ui.detach()
	ui.queue_free()
	host.queue_free()
	_done()
