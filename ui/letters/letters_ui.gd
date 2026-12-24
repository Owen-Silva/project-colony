extends Node
## Letters (lane letters-ui): the controller. Multiplayer only: main creates it in _net_attached (a live session)
## and detaches it in _net_close, so single player never has one (no button, no key, no panel button, no cost).
## Owns the write dialog, the mailbox, the bottom-left system lines and the HUD's Letters button.
##
## Per frame (MP only): one field read and an int compare (sim.letters.version, or nothing while sim.letters is
## null). Only when the version moves: recount my unread letters, update the badge, rebuild an open mailbox, and
## when a NEW unread letter is there (not ones already there when the world loaded) toast "A letter from Sam
## arrived (L to read)" with Sam in their colour and play the recorded "trade" chime
## (game/audio/chimes.gd: no code-made sound anywhere, Owen 12-09).

const Letters = preload("res://sim/letters.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const WriteDialog = preload("res://ui/letters/write_dialog.gd")
const Mailbox = preload("res://ui/letters/mailbox.gd")
const DiploScreen = preload("res://ui/diplo_screen.gd")
const PactLog = preload("res://ui/diplo/pact_log.gd")
const SysLines = preload("res://ui/letters/sys_lines.gd")
const LettersButton = preload("res://ui/letters/letters_button.gd")
const Chimes = preload("res://game/audio/chimes.gd")

const GROUP := &"letters_ui"
const TOAST_MS := 6000       # an arrival toast stays longer than the default 2.5 s

var host = null              # main (sim, me, hud, _enq), or a tool's stand-in with the same fields
var session = null
var write_dialog
var mailbox                   # shown in the desk's Letters tab
var desk                      # civs-b2: the Diplomacy desk (L, the Letters button, "Deals" in the Players panel)
var pact_log = PactLog.new()
var sys_lines
var button
var unread := 0
var toasts := 0              # tests: arrival toasts shown
var chimes := 0              # tests: chimes played
var last_toast := ""         # tests: the last arrival toast's text
var _pact_at := 0             # the tick of the next look at peace and alliances
var _seen_version := -1
var _seen_sim_id := 0
var _known := {}             # unread letter ids already counted (a toast is only for ids not in here)
var _chime: AudioStreamPlayer
var _roster := {}
var _roster_sig := ""

func _init() -> void:
	name = "LettersUI"
	add_to_group(GROUP)
	desk = DiploScreen.new()
	add_child(desk)          # first: the write dialog draws over it
	write_dialog = WriteDialog.new()
	add_child(write_dialog)
	write_dialog.set_off.connect(_set_off_toast)
	mailbox = Mailbox.new()
	add_child(mailbox)
	mailbox.reply.connect(func(pid): open_write(pid))
	mailbox.write.connect(func(): open_write(-1))
	desk.log_ = pact_log
	desk.sim_fn = _sim
	desk.infos_fn = _infos
	desk.roster_fn = roster
	desk.hold_mailbox(mailbox)
	desk.write.connect(open_write)
	sys_lines = SysLines.new()
	add_child(sys_lines)
	button = LettersButton.new()
	button.pressed.connect(toggle_mailbox)
	desk.letters_btn = button
	set_process(false)

## Godot turns processing on at READY for any script with _process (after _init), so set it again here: off
## until a session is attached (single player never attaches = zero per-frame cost).
func _ready() -> void:
	set_process(session != null)

## Start following a session (MP). `p_host` = main. Safe to call again on a re-attach (after someone joined).
func attach(p_host, p_session) -> void:
	host = p_host
	session = p_session
	sys_lines.bind(p_session)
	var sel = _field(_field(_field(host, "selection_layer"), "panel"), "card")
	sys_lines.avoid = sel if sel is Control else null
	sys_lines.covered = screen_up
	sys_lines.keep_clear = hud_rects   # lane letters-int: the lines never cover the goal cards or other HUD panels
	if host != null and host.get("hud") != null and host.hud.has_method(&"set_letters_button"):
		host.hud.set_letters_button(button)
	if host != null and host.get("hud") != null and host.hud.has_method(&"add_window"):
		host.hud.add_window(write_dialog.panel)   # simp-a 7: the Hosting line keeps off the open letter windows
		host.hud.add_window(desk.panel)
	_pact_at = 0
	_seen_version = -1
	_seen_sim_id = 0
	set_process(true)
	_check()

## The session ended (or the player went back to the title): close everything and stop.
func detach() -> void:
	set_process(false)
	write_dialog.cancel()   # lane fs-fix-ui: also a letter still finding its road with the dialog closed
	desk.close()
	sys_lines.bind(null)
	if host != null and host.get("hud") != null and host.hud.has_method(&"set_letters_button"):
		host.hud.set_letters_button(null)
	session = null
	unread = 0
	_known = {}
	button.set_unread(0)

## lane letters-int: the HUD panels the system lines keep off, as screen rects: the goal column (or its waiting strip),
## the clock / Controls card and banner, the res bar, the bottom cluster (hero bars, pack), the menu bar, the squad
## chips and the right-docked panels. Read only while a line is on screen (SysLines._process).
func hud_rects() -> Array:
	return hud_rects_of(host)

## The same for any main-like node `h` (shots and tests pass the real main).
static func hud_rects_of(h) -> Array:
	var out: Array = []
	var host = h
	if host == null or not (host is Object) or not is_instance_valid(host):
		return out
	var gc = host.get_node_or_null(^"GoalCards") if host is Node else null
	if gc != null and String(gc.get("shown")) != "" and gc.get("placed") is Rect2:
		out.append(gc.get("placed"))
	var hs = _field(host, "hud_survival")
	if hs != null:
		for m in [&"card_rect", &"help_rect", &"banner_rect"]:
			if hs.has_method(m):
				out.append(hs.call(m))
	var hc = _field(host, "hud_colony")
	if hc != null:
		for m in [&"top_rect", &"bottom_rect", &"menu_bar_rect"]:
			if hc.has_method(m):
				out.append(hc.call(m))
		if hc.has_method(&"side_rects"):
			out.append_array(hc.side_rects())
	var row = _field(_field(host, "squad_chips"), "_row")
	if row is Control and row.is_visible_in_tree():
		for c in row.get_children():
			if c is Control and c.is_visible_in_tree():
				out.append(c.get_global_rect())
	var r := []
	for x in out:
		if x is Rect2 and x.has_area():
			r.append(x)
	return r

## A full screen (they share the system lines' layer 8) or a modal is up: the lines hide under it. Called only while
## a line is on screen (SysLines._process), never otherwise.
const SCREENS := ["overview", "gov_screen", "people_screen", "world_requests", "army_screen", "tech_screen",
	"econ_screen", "storage_screen", "inventory", "trade_screen", "helper"]

func screen_up() -> bool:
	if host == null or not is_instance_valid(host):
		return false
	if host.has_method(&"_modal") and bool(host.call(&"_modal")):
		return true
	for f in SCREENS:
		var o = _field(host, String(f))
		if o != null and o is Object and is_instance_valid(o) and o.has_method(&"is_open") and bool(o.call(&"is_open")):
			return true
	return false

func is_on() -> bool:
	return session != null and is_processing()

func is_open() -> bool:
	return write_dialog.is_open() or desk.is_open()

## Esc: the top-most letters window closes (true = something closed).
func escape() -> bool:
	if write_dialog.is_open():
		write_dialog.close()
		return true
	if desk.is_open():
		desk.escape()
		return true
	return false

## A key while a letters window is open (the text box not focused): L closes the desk, the rest is swallowed.
func key(k: Key) -> bool:
	if k == KEY_L and desk.is_open() and not write_dialog.is_open():
		desk.close()
	return true

## L and the Letters button: the Diplomacy desk, at the player with the newest thing for me.
func toggle_mailbox() -> void:
	if not is_on():
		return
	if desk.is_open():
		desk.close()
		return
	open_deals(-1)

## civs-b2: the desk at player `pid` (-1 = it picks). "Deals" in the Players panel lands here.
func open_deals(pid: int) -> void:
	if not is_on():
		return
	write_dialog.close()
	_close_players_panel()
	desk.enq = _enq_fn()
	desk.open(_me(), pid)
	var hud = host.get("hud") if host != null else null
	if desk.is_open() and last_toast != "" and hud != null and hud.has_method(&"drop_toast"):
		hud.drop_toast(last_toast)   # "L to read" is answered

## The write dialog to `to` (-1 = the first other colony). The Players panel's "Write letter" and Reply land here.
func open_write(to: int) -> void:
	if not is_on():
		return
	_close_players_panel()
	write_dialog.open(_sim(), _me(), to, roster(), _enq_fn())

## The roster by pid (players_info rows), rebuilt only when it changes.
func roster() -> Dictionary:
	if session == null or not session.has_method(&"players_info"):
		return {}
	var list: Array = session.players_info()
	var sig := str(list.size())
	for p in list:
		sig += "|%d:%s:%d" % [int(p.get("pid", -1)), String(p.get("name", "")), int(p.get("color", 0))]
	if sig != _roster_sig:
		_roster_sig = sig
		_roster = LettersView.roster_map(list)
	return _roster

func _process(_dt: float) -> void:
	_check()

## The per-frame check: an int compare unless sim.letters moved.
func _check() -> void:
	var s = _sim()
	if s != null and (int(s.tick) >= _pact_at or int(s.tick) < _pact_at - PactLog.EVERY):   # civs-b2: peace and alliance changes for the desk (the second half: another world, earlier in time)
		_pact_at = int(s.tick) + PactLog.EVERY
		pact_log.sample(s, _me(), func(pid): return LettersView.name_of(_sim(), pid, roster()))
		_pact_news(pact_log.take_news())
	if desk.is_open() and desk.tab == "players" and pact_log.unseen.erase(desk.pid):
		_badge()
	var lt = LettersView.letters_of(s)
	var sid: int = s.get_instance_id() if s != null else 0
	if lt == null:
		_seen_sim_id = sid       # seen this world with no letters yet: its first letter is news (toast), not a load
		_seen_version = -1
		return
	if int(lt.version) == _seen_version and sid == _seen_sim_id:
		return
	var fresh := sid != _seen_sim_id          # a new world (load / join): what is there now is not news
	_seen_version = int(lt.version)
	_seen_sim_id = sid
	_recount(lt, fresh)

func _recount(lt, fresh: bool) -> void:
	var me := _me()
	var news: Array = []
	var now_known := {}
	for l in lt.inbox(me):
		if bool(l.read):
			break                                  # inbox(): unread first
		now_known[int(l.id)] = true
		if not fresh and not _known.has(int(l.id)):
			news.append(l)
	_known = now_known
	unread = now_known.size()
	_badge()
	if mailbox.is_open():
		mailbox.changed()
	if not news.is_empty():
		_arrived(news)

## The number on the Letters button: unread letters, and what other players did about peace that I have not opened.
func _badge() -> void:
	button.set_unread(unread + pact_log.unseen_count())

## playfix-1222: another player offers peace or an alliance, says yes to mine, or breaks one. Said as a deal is.
func _pact_news(news: Array) -> void:
	_badge()
	if news.is_empty():
		return
	var n: Dictionary = news.back()
	var tail := "" if desk.is_open() else " (L to read)"
	var nm := LettersView.name_of(_sim(), int(n.pid), roster())
	last_toast = "%s %s%s" % [nm, n.text, tail]
	_say([[nm, LettersView.color_of(_sim(), int(n.pid), roster())], [n.text + tail]])

## Toast the newest arrival (or "N letters arrived") and chime once.
func _arrived(news: Array) -> void:
	var l: Dictionary = news[0]
	var from := int(l.from)
	var nm := LettersView.name_of(_sim(), from, roster())
	var col := LettersView.color_of(_sim(), from, roster())
	var parts: Array
	var deal := _deal_of(l)
	var tail := "" if desk.is_open() else " (L to read)"   # civs-b2: with the desk open, L would close it
	if news.size() == 1 and not deal.is_empty():      # civs-b2: an offer, a counter-offer, or a deal's goods
		if int(deal.letter) == int(l.id):
			last_toast = "%s offers you a deal%s" % [nm, tail]
			parts = [[nm, col], ["offers you a deal" + tail]]
		else:
			last_toast = "The goods from %s arrived%s" % [nm, tail]
			parts = [["The goods from"], [nm, col], ["arrived" + tail]]
	elif news.size() == 1:
		var lead: String = "A gift from" if LettersView.gift_only(l) else "A letter from"   # C3: a gift sent on its own
		last_toast = "%s %s arrived%s" % [lead, nm, tail]
		parts = [[lead], [nm, col], ["arrived" + tail]]
	else:
		last_toast = "%d letters arrived%s" % [news.size(), tail]
		parts = []
	_say(parts)

## Shows last_toast (`parts` = the same words with the name in its colour) and chimes once.
func _say(parts: Array) -> void:
	if desk.is_open():
		parts = []               # the gap beside the open desk is narrow, and the HUD wraps only a plain toast
	toasts += 1
	var hud = host.get("hud") if host != null else null
	if hud != null and hud.has_method(&"news"):
		hud.news(last_toast, parts, TOAST_MS, true)
	elif hud != null and hud.has_method(&"toast"):
		hud.toast(last_toast, parts)
		if "_toast_until" in hud:
			hud._toast_until = Time.get_ticks_msec() + TOAST_MS
	_play_chime()

## The trade deal a letter belongs to ({} = a plain letter).
func _deal_of(l: Dictionary) -> Dictionary:
	var s = _sim()
	var dl = s.get("deals") if s != null else null
	return dl.deal(int(l.deal)) if dl != null and int(l.get("deal", 0)) > 0 else {}

## Lane fs-int (item i): the letter left; say who carries it and the real road time (the dialog has closed).
func _set_off_toast(text: String) -> void:
	var hud = host.get("hud") if host != null else null
	if hud != null and hud.has_method(&"toast"):
		hud.toast(text)

func _play_chime() -> void:
	chimes += 1
	if DisplayServer.get_name() == "headless":
		return
	if _chime == null:
		var st: AudioStream = Chimes.stream("trade")
		if st == null:
			return
		_chime = AudioStreamPlayer.new()
		_chime.name = "Chime"
		_chime.stream = st
		_chime.volume_db = Chimes.db_of("trade")
		for b in [&"ui", &"UI"]:
			if AudioServer.get_bus_index(b) >= 0:
				_chime.bus = b
				break
		add_child(_chime)
	_chime.play()

func _sim():
	return host.get("sim") if host != null else null

func _me() -> int:
	return int(host.get("me")) if host != null and host.get("me") != null else 0

func _infos() -> Array:
	return session.players_info() if session != null and session.has_method(&"players_info") else []

func _enq_fn() -> Callable:
	return Callable(host, "_enq") if host != null and host.has_method(&"_enq") else Callable()

func _close_players_panel() -> void:
	if not is_inside_tree():
		return
	for p in get_tree().get_nodes_in_group(&"players_panel"):
		if p.has_method(&"close"):
			p.close()

static func _field(o, f: String):
	if o == null or not (o is Object) or not is_instance_valid(o):
		return null
	return o.get(f)
