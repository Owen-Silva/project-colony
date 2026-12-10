extends CanvasLayer
## Letters (lane letters-ui): the write dialog. "To" (another colony, prefilled from the Players panel row or a
## Reply), the letter (plain text, x/280), an optional gift (one GIFTABLE resource, 1..min(GIFT_CAP, free public
## stock)), how long the courier takes ("about N min") and Send. Every reason the letter can't go shows inline
## (LettersView.check) and greys Send out. Send hands Commands.letter (text through Letters.clean) to `enq`
## (main._enq: the PLAYER command gets `by = me`). Built in the waypoint dialog's look (GamePanel, dim behind).
## Rebuilt only on open / an edit, never per frame.

signal closed

const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")

const BODY_ART := Vector2(286, 74)

var root: Control
var panel: PanelContainer
var to_pick: OptionButton
var to_swatch: Panel
var body: TextEdit
var counter: Label
var gift_pick: OptionButton
var amount_row: HBoxContainer
var minus_btn: Button
var plus_btn: Button
var amount_label: Label
var amount_max_label: Label
var travel_label: Label
var reason_label: Label
var send_btn: Button
var cancel_btn: Button

var sim = null
var me := -1
var roster := {}              # pid -> players_info() row (names / colours as the Players panel shows them)
var enq: Callable             # main._enq
var to := -1
var res := ""                 # GIFTABLE id, "" = no gift
var amount := 0
var sends := 0                # tests: letters handed to enq
var _pids: Array = []         # to_pick index -> pid
var _gifts: Array = []        # gift_pick index - 1 -> [id, name, free]
var _open := false

func _init() -> void:
	layer = 12
	root = Control.new()
	root.name = "LetterWrite"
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
	center.add_child(panel)
	var col := EUI.vbox(panel, 5)

	var top := EUI.hbox(col, 4)
	EUI.label(top, "Write a letter", 2)
	EUI.spacer(top)
	EUI.label(top, "Esc cancel", 1).modulate = Color(1, 1, 1, 0.6)

	var to_row := EUI.hbox(col, 4)
	EUI.cell(to_row, "To", 34)
	to_swatch = PlayersPanel.swatch(Color.WHITE)
	to_row.add_child(to_swatch)
	to_pick = OptionButton.new()
	to_pick.name = "To"
	to_pick.focus_mode = Control.FOCUS_NONE
	to_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_font(to_pick, 1)
	GameTheme.set_min(to_pick, Vector2(0, 15))
	to_pick.item_selected.connect(func(i): pick_to(int(_pids[i]) if i >= 0 and i < _pids.size() else -1))
	to_row.add_child(to_pick)

	body = TextEdit.new()
	body.name = "Body"
	body.placeholder_text = "Write your letter..."
	body.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	body.scroll_fit_content_height = false
	GameTheme.set_font(body, 1)
	GameTheme.set_min(body, BODY_ART)
	body.text_changed.connect(_on_text)
	body.gui_input.connect(_on_body_input)
	col.add_child(body)
	var crow := EUI.hbox(col, 4)
	EUI.note(crow, "Plain text. A courier walks it over.")
	EUI.spacer(crow)
	counter = EUI.label(crow, "0/%d" % Letters.MAX_TEXT)
	counter.name = "Counter"

	var gift_row := EUI.hbox(col, 4)
	EUI.cell(gift_row, "Gift", 34)
	gift_pick = OptionButton.new()
	gift_pick.name = "Gift"
	gift_pick.focus_mode = Control.FOCUS_NONE
	gift_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_font(gift_pick, 1)
	GameTheme.set_min(gift_pick, Vector2(0, 15))
	gift_pick.item_selected.connect(func(i): pick_gift(String(_gifts[i - 1][0]) if i >= 1 and i <= _gifts.size() else ""))
	gift_row.add_child(gift_pick)
	amount_row = EUI.hbox(gift_row, 2)
	amount_row.name = "Amount"
	minus_btn = EUI.button(amount_row, "-")
	minus_btn.name = "Less"
	GameTheme.set_min(minus_btn, Vector2(15, 15))
	minus_btn.pressed.connect(func(): set_amount(amount - 1))
	amount_label = EUI.cell(amount_row, "0", 20)
	amount_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plus_btn = EUI.button(amount_row, "+")
	plus_btn.name = "More"
	GameTheme.set_min(plus_btn, Vector2(15, 15))
	plus_btn.pressed.connect(func(): set_amount(amount + 1))
	amount_max_label = EUI.note(amount_row, "")

	travel_label = EUI.note(col, "")
	travel_label.name = "Travel"
	reason_label = EUI.label(col, "")
	reason_label.name = "Reason"
	reason_label.add_theme_color_override(&"font_color", EUI.BAD)
	reason_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(reason_label, Vector2(BODY_ART.x, 0))

	var btns := EUI.hbox(col, 4)
	EUI.spacer(btns)
	cancel_btn = EUI.button(btns, "Cancel", 17)
	cancel_btn.name = "Cancel"
	GameTheme.set_min(cancel_btn, Vector2(50, 17))
	cancel_btn.pressed.connect(close)
	send_btn = EUI.button(btns, "Send", 17)
	send_btn.name = "Send"
	GameTheme.set_min(send_btn, Vector2(50, 17))
	send_btn.pressed.connect(send)
	root.visible = false

# --- Public API ------------------------------------------------------------------------

## Open to `p_to` (-1 = the first other colony). `p_roster` = players_info() rows by pid; `p_enq` = main._enq.
func open(p_sim, p_me: int, p_to: int, p_roster: Dictionary, p_enq: Callable) -> void:
	sim = p_sim
	me = p_me
	roster = p_roster
	enq = p_enq
	_open = true
	body.text = ""
	res = ""
	amount = 0
	_fill_to(p_to)
	_fill_gifts()
	_refresh()
	root.visible = true
	if body.is_inside_tree():
		body.grab_focus()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	var f: Control = root.get_viewport().gui_get_focus_owner() if root.is_inside_tree() else null
	if f != null and root.is_ancestor_of(f):
		f.release_focus()
	closed.emit()

func is_open() -> bool:
	return _open

func pick_to(pid: int) -> void:
	to = pid
	_refresh()

func pick_gift(id: String) -> void:
	res = id
	var mx := LettersView.gift_max(_colony(), res)
	amount = mini(maxi(amount, 1), mx) if res != "" else 0
	_refresh()

func set_amount(n: int) -> void:
	if res == "":
		return
	amount = clampi(n, 1, maxi(1, LettersView.gift_max(_colony(), res)))
	_refresh()

## The inline reason the letter can't go ("" = it can).
func reason() -> String:
	return LettersView.check(sim, me, to, body.text, res, amount)

## Send: the cleaned text and the gift go to the sim as one PLAYER command; the dialog closes.
func send() -> void:
	if not _open or reason() != "":
		_refresh()
		return
	var cmd := Commands.letter(int(sim.tick), to, Letters.clean(body.text), res, amount if res != "" else 0)
	sends += 1
	if enq.is_valid():
		enq.call(cmd)
	close()

## Keys main forwards while the dialog is up and the body box is not focused: everything is swallowed.
func key(_k: Key) -> bool:
	return true

# --- Internals -------------------------------------------------------------------------

func _colony():
	return sim.players[me].colony if LettersView.player_ok(sim, me) else null

func _fill_to(p_to: int) -> void:
	to_pick.clear()
	_pids = LettersView.recipients(sim, me)
	for pid in _pids:
		to_pick.add_item(LettersView.name_of(sim, pid, roster))
	to = p_to if p_to in _pids else (int(_pids[0]) if not _pids.is_empty() else -1)
	if to >= 0:
		to_pick.select(_pids.find(to))

func _fill_gifts() -> void:
	gift_pick.clear()
	_gifts = LettersView.gift_choices(_colony())
	gift_pick.add_item("No gift")
	for g in _gifts:
		gift_pick.add_item("%s (%d free)" % [String(g[1]).capitalize(), int(g[2])])
	gift_pick.select(0)

func _refresh() -> void:
	var n := body.text.length()
	counter.text = "%d/%d" % [n, Letters.MAX_TEXT]
	counter.add_theme_color_override(&"font_color", EUI.BAD if n >= Letters.MAX_TEXT else EUI.MUTED)
	to_swatch.visible = to >= 0
	if to >= 0:
		(to_swatch.get_theme_stylebox(&"panel") as StyleBoxFlat).bg_color = LettersView.color_of(sim, to, roster)
		to_swatch.queue_redraw()
	var gifting := res != ""
	var gi := 0                      # keep the dropdown on the picked gift (pick_gift from code doesn't go through it)
	for i in _gifts.size():
		if String(_gifts[i][0]) == res:
			gi = i + 1
	if gift_pick.selected != gi and gi < gift_pick.item_count:
		gift_pick.select(gi)
	minus_btn.disabled = not gifting or amount <= 1
	var mx := LettersView.gift_max(_colony(), res)
	plus_btn.disabled = not gifting or amount >= mx
	amount_row.modulate.a = 1.0 if gifting else 0.45
	amount_label.text = str(amount) if gifting else "-"
	amount_max_label.text = "of %d" % mx if gifting else ""
	if to >= 0:
		var d := LettersView.home_dist(sim, me, to)
		travel_label.text = "The courier reaches %s in %s." % [LettersView.name_of(sim, to, roster), LettersView.travel_text(LettersView.travel_secs(d))]
	else:
		travel_label.text = "No other colony to write to yet."
	var why := reason()
	# An empty letter is the normal starting state: say it quietly, not in red.
	reason_label.text = why
	reason_label.add_theme_color_override(&"font_color", EUI.MUTED if why == "Write something first." else EUI.BAD)
	send_btn.disabled = why != ""
	send_btn.tooltip_text = why

func _on_text() -> void:
	if body.text.length() > Letters.MAX_TEXT:
		var line := body.get_caret_line()
		var c := body.get_caret_column()
		body.text = body.text.substr(0, Letters.MAX_TEXT)
		body.set_caret_line(mini(line, body.get_line_count() - 1))
		body.set_caret_column(c)
	_refresh()

func _on_body_input(ev: InputEvent) -> void:
	var k := ev as InputEventKey
	if k != null and k.pressed and k.physical_keycode == KEY_ESCAPE:
		body.accept_event()
		close()

func _input(ev: InputEvent) -> void:
	if not _open:
		return
	var k := ev as InputEventKey
	if k != null and k.pressed and not k.echo and k.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
