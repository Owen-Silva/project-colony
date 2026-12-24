extends CanvasLayer
## Letters (lane letters-ui): the mailbox (L). Two tabs:
##   Inbox: letters delivered to me, unread first (marked "New"), then newest; who sent it (name in their colour),
##          when, the text, any gift, and Reply (opens the write dialog to that colony).
##   Sent:  my letters, newest first: on the way / delivered / lost, and the gift (how many the other colony kept).
## A gift sent on its own (no text, C3) reads "A gift from Mia" in the Inbox and "A gift to Mia" in Sent.
## Showing the Inbox marks every unread letter read with ONE Commands.letter_read (ids batched); the "New" marks
## stay until the mailbox closes so the player still sees which ones were new. Rebuilt only on open, a tab switch
## or sim.letters.version changing (the controller calls refresh()), never per frame.

signal closed
signal reply(pid: int)
signal write
signal thread(pid: int)       # civs-b2: "See the deal": the desk shows that player's thread

const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")

const PANEL_ART := Vector2(320, 0)
const LIST_ART := Vector2(310, 200)

var root: Control
var panel: PanelContainer
var col: VBoxContainer
var top: HBoxContainer
var inbox_btn: Button
var sent_btn: Button
var list: VBoxContainer
var empty_label: Label
var write_btn: Button
var close_btn: Button

var sim = null
var me := -1
var roster := {}
var enq: Callable
var tab := "inbox"
var builds := 0               # tests: rebuilds (never per frame)
var cards := []               # tests: the letter dicts shown, in order
var read_sent := 0            # tests: letter_read commands sent
var embedded := false         # civs-b2: the content stands in the Diplomacy desk's Letters tab
var _new := {}                # letter id -> true: unread when this opening showed it (keeps "New" until close)
var _open := false
var _late := false            # letters came while a button in the list was held down: drawn after it is let go

func _init() -> void:
	layer = 12
	root = Control.new()
	root.name = "Mailbox"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.35)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	GameTheme.set_min(panel, PANEL_ART)
	center.add_child(panel)
	col = EUI.vbox(panel, 5)

	top = EUI.hbox(col, 4)
	EUI.label(top, "Letters", 2)
	EUI.spacer(top)
	EUI.label(top, "L or Esc close", 1).modulate = Color(1, 1, 1, 0.6)

	var tabs := EUI.hbox(col, 3)
	inbox_btn = EUI.button(tabs, "Inbox")
	inbox_btn.name = "Inbox"
	inbox_btn.toggle_mode = true
	GameTheme.set_min(inbox_btn, Vector2(60, 15))
	inbox_btn.pressed.connect(func(): show_tab("inbox"))
	sent_btn = EUI.button(tabs, "Sent")
	sent_btn.name = "Sent"
	sent_btn.toggle_mode = true
	GameTheme.set_min(sent_btn, Vector2(60, 15))
	sent_btn.pressed.connect(func(): show_tab("sent"))

	list = EUI.scroll(col, LIST_ART)
	list.name = "List"
	GameTheme.set_sep(list, 3)
	empty_label = EUI.note(col, "")
	empty_label.name = "Empty"

	var btns := EUI.hbox(col, 4)
	write_btn = EUI.button(btns, "Write a letter", 17)
	write_btn.name = "Write"
	write_btn.pressed.connect(func(): write.emit())
	EUI.spacer(btns)
	close_btn = EUI.button(btns, "Close", 17)
	close_btn.name = "Close"
	GameTheme.set_min(close_btn, Vector2(50, 17))
	close_btn.pressed.connect(close)
	root.visible = false

# --- Public API ------------------------------------------------------------------------

## civs-b2: the lists move into `parent` (the Diplomacy desk's Letters tab); this window itself never shows then.
func embed(parent: Control) -> void:
	embedded = true
	panel.remove_child(col)
	parent.add_child(col)
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(list.get_parent(), Vector2.ZERO)      # the desk sets the height, the list takes what is left
	empty_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	empty_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	top.visible = false
	close_btn.visible = false

func open(p_sim, p_me: int, p_roster: Dictionary, p_enq: Callable, p_tab := "inbox") -> void:
	sim = p_sim
	me = p_me
	roster = p_roster
	enq = p_enq
	_open = true
	_new = {}
	root.visible = not embedded
	show_tab(p_tab)

func close() -> void:
	if not _open:
		return
	_open = false
	_new = {}
	root.visible = false
	closed.emit()

func is_open() -> bool:
	return _open

## sim.letters moved (letters_ui): the open tab is drawn again, once a button held in it is let go.
func changed() -> void:
	_late = EUI.held(list)
	if not _late:
		refresh()

func _process(_dt: float) -> void:
	if _late:
		changed()

func show_tab(t: String) -> void:
	tab = t if t == "sent" else "inbox"
	inbox_btn.button_pressed = tab == "inbox"
	sent_btn.button_pressed = tab == "sent"
	refresh()

## Rebuild the open tab (on open, a tab switch, or sim.letters.version changing). Showing the Inbox sends one
## letter_read for every unread letter in it.
func refresh() -> void:
	_late = false
	if not _open:
		return
	builds += 1
	EUI.clear(list)
	cards = []
	var lt = LettersView.letters_of(sim)
	var rows: Array = []
	if lt != null:
		rows = lt.inbox(me) if tab == "inbox" else lt.sent(me)
	var unread_ids: Array = []
	for l in rows:
		if tab == "inbox" and not bool(l.read):
			_new[int(l.id)] = true
			unread_ids.append(int(l.id))
	for l in rows:
		cards.append(l)
		if tab == "inbox":
			_inbox_card(l)
		else:
			_sent_card(l)
	if rows.is_empty():
		empty_label.text = "No letters yet. Couriers bring them from other colonies." if tab == "inbox" \
				else ("You haven't sent a letter yet. Write one from here or the Players panel." if LettersView.has_colony(sim, me) \
				else Contract.NO_COLONY + ", so there is no courier to send.")
	empty_label.visible = rows.is_empty()
	(list.get_parent() as Control).visible = not (embedded and rows.is_empty())      # the words stand where the letters would
	write_btn.disabled = LettersView.recipients(sim, me).is_empty()
	var home := LettersView.has_colony(sim, me)
	if write_btn.visible != home:
		write_btn.visible = home                 # lane space2: a courier needs a colony to walk from
	inbox_btn.text = "Inbox (%d)" % unread_ids.size() if not unread_ids.is_empty() else "Inbox"
	if not unread_ids.is_empty():
		read_sent += 1
		if enq.is_valid():
			enq.call(Commands.letter_read(int(sim.tick), unread_ids))

## Keys main forwards while the mailbox is up: L closes (handled by main), everything else is swallowed.
func key(_k: Key) -> bool:
	return true

# --- Internals -------------------------------------------------------------------------

func _head(card: VBoxContainer, pid: int, prefix: String) -> HBoxContainer:
	var h := EUI.hbox(card, 3)
	h.add_child(PlayersPanel.swatch(LettersView.color_of(sim, pid, roster)))
	EUI.label(h, prefix)
	var nm := EUI.label(h, LettersView.name_of(sim, pid, roster))
	nm.name = "Who"
	nm.add_theme_color_override(&"font_color", _ink(LettersView.color_of(sim, pid, roster)))
	EUI.spacer(h)
	return h

func _text(card: VBoxContainer, s: String) -> void:
	var t := EUI.label(card, s)
	t.name = "Text"
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	GameTheme.set_min(t, Vector2(LIST_ART.x - 24, 0))

func _inbox_card(l: Dictionary) -> void:
	var card := EUI.card(list)
	card.get_parent().name = "Letter_%d" % int(l.id)
	var h := _head(card, int(l.from), "From")
	if _new.has(int(l.id)):
		var nw := EUI.label(h, "New")
		nw.name = "New"
		nw.add_theme_color_override(&"font_color", EUI.GOOD)
	EUI.note(h, LettersView.ago_text(int(sim.tick), int(l.get("at", l.sent))))
	_text(card, LettersView.card_text(l, false, LettersView.name_of(sim, int(l.from), roster)))
	var foot := EUI.hbox(card, 4)
	var g := LettersView.gift_text(l, false)
	if g != "":
		var gl := EUI.label(foot, g)
		gl.name = "Gift"
		gl.add_theme_color_override(&"font_color", EUI.GOOD)
	EUI.spacer(foot)
	var from := int(l.from)
	if embedded and int(l.get("deal", 0)) > 0:      # civs-b2: an offer, or the goods of a deal
		var tb := EUI.button(foot, "See the deal")
		tb.name = "SeeDeal"
		tb.pressed.connect(func(): thread.emit(from))
	var rb := EUI.button(foot, "Reply")
	rb.name = "Reply"
	GameTheme.set_min(rb, Vector2(44, 15))
	rb.disabled = not (from in LettersView.recipients(sim, me))
	rb.visible = LettersView.has_colony(sim, me)
	rb.pressed.connect(func(): reply.emit(from))

## Lane fs-int (item i): a foot letter on the road says a colonist carries it and the real road time of its path
## (the sim's own courier, leg 0); anything else keeps state_text.
func _sent_state(l: Dictionary) -> String:
	var base := LettersView.state_text(l)
	if String(l.get("state", "")) != "road" or int(l.get("mode", 0)) != 0:
		return base
	var lt = LettersView.letters_of(sim)
	if lt == null:
		return base
	for c in lt.couriers:
		if int(c.letter) == int(l.id) and int(c.leg) == 0:
			return LettersView.road_state_text(LettersView.path_secs(c.path, c.get("wet", PackedByteArray())))
	return base

func _sent_card(l: Dictionary) -> void:
	var card := EUI.card(list)
	card.get_parent().name = "Letter_%d" % int(l.id)
	var to := int(l.to)
	var h := _head(card, to, "To")
	var st := EUI.label(h, _sent_state(l))
	st.name = "State"
	match String(l.state):
		"delivered":
			st.add_theme_color_override(&"font_color", EUI.GOOD)
		"lost":
			st.add_theme_color_override(&"font_color", EUI.BAD)
		_:
			st.add_theme_color_override(&"font_color", EUI.MUTED)
	EUI.note(h, LettersView.ago_text(int(sim.tick), int(l.sent)))
	_text(card, LettersView.card_text(l, true, LettersView.name_of(sim, to, roster)))
	var g := LettersView.gift_text(l, true, LettersView.name_of(sim, to, roster))
	if g != "":
		var gl := EUI.note(card, "Gift: " + g)
		gl.name = "Gift"

## A player colour dark enough to read on the parchment card (the raw colours are picked for the map).
static func _ink(c: Color) -> Color:
	return c.darkened(0.35)
