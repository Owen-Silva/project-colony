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
const SysLines = preload("res://ui/letters/sys_lines.gd")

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
			agents.append(i)

class FakePlayer extends RefCounted:
	var name := ""
	var color := 0
	var defeated := false
	var colony = null

class FakeSim extends RefCounted:
	var tick := 9000
	var players: Array = []
	var letters = null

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
	t.check(ui.mailbox.is_open(), "L opens the mailbox")
	ui.open_write(1)
	t.check(ui.write_dialog.is_open() and not ui.mailbox.is_open(), "write opens over (and closes) the mailbox")
	t.check(ui.key(KEY_L) and ui.write_dialog.is_open(), "L while writing is swallowed, the dialog stays")
	t.check(ui.escape() and not ui.is_open(), "Esc closes the write dialog")
	ui.toggle_mailbox()
	t.check(ui.key(KEY_L) and not ui.mailbox.is_open(), "L closes the open mailbox")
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
	wd.send()
	t.check(sent.size() == 1, "one command")
	if sent.size() == 1:
		var c: Dictionary = sent[0]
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
	t.check(String(p.buttons["letter_1"].text) == "Write letter", "label: %s" % p.buttons["letter_1"].text)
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
	sl._now_override = 50000 + SysLines.SHOW_MS + 10
	sl._process(0.0)
	t.check(sl.shown.is_empty() and not sl.is_processing(), "faded out, then no per-frame work")
	sl.bind(null)
	s.sys_line.emit({"text": "Ana joined", "pid": 3, "color": 3, "ms": 60000})
	t.check(sl.shown.is_empty(), "unbound: nothing")
	sl.queue_free()
	_done()
