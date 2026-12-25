extends CanvasLayer
## Multiplayer: the Players panel (lane mp-ui-s4). One row per player with a colony in this world: their colour
## swatch (Player.COLORS[info.color]), name, civ, online / offline, "(you)" and a Host marker. The host also gets
## Kick (online players), Ban (asks once more first), "Move to a new PC" (a one-time claim code for that colony, shown
## under the invite code with Copy and Cancel, to send to the friend privately) and the invite code with Copy and
## "New invite code".
## Opens from the People screen's "Players" button and from the HUD's "<n>/6 online" chip (multiplayer only).
## The session is duck-typed (net/session.gd, or a fake in tests and tools/mp_ui_shots.gd): players_info(),
## signal roster_changed, vars role / code, funcs kick(pid) / ban(pid) -> "" or why not, rotate_code() -> code;
## optional new_claim(pid) / cancel_claim(pid) -> "" or why not, claim_info(pid) -> {code, expires} (info.claim).
## Server mode (lane sm-app; net/session.gd's admin API, every part optional): is_admin() gates the admin controls
## (else role == "host"), so a server's own process shows none and the client playing colony 0 gets them all;
## server_mode() adds "Stop server" (asks once more); new_link(pid) / cancel_link(pid) / link_info(pid) {code, expires}
## = "Add another PC" (a link code that adds a PC to a colony; both PCs keep playing it); linked_pcs(pid) ->
## [{id, added, linked, online}] lists a colony's PCs (short id = first 8 hex of the key hash) with Remove ->
## unlink(pid, id); stop_server(); signal admin_note(op, why) (an admin client's outcome: "" = done) -> msg_label.
## On an admin client the calls return "" at once and the outcome arrives as admin_note + roster_changed.
## Cost: closed = nothing (hidden, not connected). Open = rows rebuilt only on roster_changed (never per frame).

signal closed
signal removing(pid: int)           # the host is kicking / banning this player from here (sent BEFORE the call:
                                    # the session emits roster_changed inside kick(), and the HUD's toast says why)
signal write_letter(pid: int)         # lane letters-ui: a row's "Write letter" (the letters controller opens the dialog)
signal kept(pid: int)               # ...and the session refused it after all

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const Player = preload("res://sim/player.gd")
const Contract = preload("res://ui/contract.gd")
const PingBars = preload("res://ui/ping_bars.gd")
const Goals = preload("res://sim/goals.gd")   # lane goal-cards: each row's goal line
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Rel = preload("res://sim/army/relations.gd")   # lane pacts: peace and alliances

const PACT_S := 0.25                # lane pacts: how often the open panel looks at the pacts (reads only)
const PACT_WAIT_S := 2.0            # a pressed pact button rests until its row changes, at most this long
const GROUP := &"players_panel"     # one panel per game: the HUD chip and the People screen share it
const MAX_PLAYERS := 6
const PANEL_ART := Vector2(330, 0)
const PHONE_MARGIN := 4.0            # lane gov-phone: art px left free around the panel on a phone
const SWATCH_ART := Vector2(10, 10)
const ROW_NAME_ART := 96
const ROW_NAME_MAX := 128         # lane pacts-2: the name / house name columns grow to the widest one in the list, up to these
const ROW_CIV_MAX := 96           # (16 letters + "(you)"): with every host button the panel stays inside 640 art px
const ROW_CIV_ART := 64           # the house name keeps room for "House Alice" (clipped past that) next to the host's buttons

static var removed_pids := {}       # pids the host kicked / banned from a Players panel (the HUD's "was removed by
                                    # the host" toast; set BEFORE the call: kick() emits roster_changed inside)
var session                          # the live session (see above), or null
var root: Control
var panel: PanelContainer
var count_label: Label
var list_box: VBoxContainer
var host_box: VBoxContainer          # host only: the invite code row
var code_label: Label
var claim_box: VBoxContainer         # host only: the working claim codes (Move to a new PC), hidden when none
var msg_label: Label                 # the last action's result, in friendly words
var rows := {}                       # pid -> the row's HBoxContainer (tests read these)
var buttons := {}                    # "kick_<pid>" / "ban_<pid>" / "move_<pid>" / "claim_copy_<pid>" /
                                     # "claim_cancel_<pid>" / "copy" / "new_code" -> Button; server mode adds
                                     # "link_<pid>" / "link_copy_<pid>" / "link_cancel_<pid>" / "unlink_<pid>_<id>"
                                     # / "stop"
var link_box: VBoxContainer          # admin only: the working link codes (Add another PC), hidden when none
var stop_button: Button              # admin of a server only: "Stop server" (asks once more)
var builds := 0                      # how many times the rows were rebuilt (tests: never per frame)
var ping_updates := 0                # in-place ping refreshes (tests: no rebuild on a ping table)
var phone := false                   # lane gov-phone: a phone held upright (EconPhone.upright): rows wrap, the list scrolls
var _place: Array = []                # phone-hud: the line to come back to after the phone was turned (_place_now)
var page_scroll: ScrollContainer     # ...in here (only there on a phone, and in a wide window the panel is too tall for)
var _page: VBoxContainer
var _pad: MarginContainer            # round _page: BAR_GAP between the rows' buttons and the scroll bar
const BAR_GAP := 1                   # art px, as in the Build and army lists
var _open := false
var _places: Array = []              # SPACE: the place words of the last rebuild (_place_words)
var _letters_on := false             # lane letters-ui: I play in this world (a row is mine): other rows get "Write letter"
var _acts_art := 0.0                 # polish-1210e: the button column's width in art px (every row's Actions box)
var _ban_ask := -1                   # pid whose Ban button asks "Ban for good?" (second press bans)
var _stop_ask := false               # "Stop server" asks "Stop for everyone?" (second press stops)
var _pact_seen := {}                 # lane pacts: pid -> the pact_view its line shows now
var _pact_wait := {}                 # pid -> seconds its buttons still rest after a press
var _pact_ask := -1                  # pid whose Break button asks "Break it?" (second press breaks)
var _pact_t := 0.0
var _late := false                   # the roster changed while a button here was held down: drawn after it is let go
var _ban_code := ""                  # the invite code before the last ban (a ban can change it: _ban_line)
var _asked := {}                     # op -> pid the admin client last asked for (names the admin_note line)

func _init() -> void:
	layer = 12
	add_to_group(GROUP)
	root = Control.new()
	root.name = "PlayersRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _on_view())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.gui_input.connect(_on_backdrop_input)
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.45)      # the same dim as the People screen
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "PlayersPanel"
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	GameTheme.set_min(panel, PANEL_ART)
	center.add_child(panel)
	panel.minimum_size_changed.connect(_fit_tall, CONNECT_DEFERRED)
	var col := EUI.vbox(panel, 3)
	var top := EUI.hbox(col, 6)
	var title := Label.new()
	title.text = "Players"
	title.theme_type_variation = &"PanelTitle"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(title)
	count_label = EUI.note(top, "")
	count_label.name = "Count"
	EUI.spacer(top)
	var x := EUI.button(top, "Close")
	x.name = "Close"
	x.pressed.connect(close)
	list_box = EUI.vbox(col, 2)
	list_box.name = "List"
	host_box = EUI.vbox(col, 2)
	host_box.name = "Host"
	EUI.heading(host_box, "Invite code")
	var cr := EUI.hbox(host_box, 4)
	code_label = EUI.label(cr, "")
	code_label.name = "Code"
	EUI.spacer(cr)
	var cp := EUI.button(cr, "Copy")
	cp.name = "Copy"
	cp.pressed.connect(copy_code)
	buttons["copy"] = cp
	var nc := EUI.button(cr, "New invite code")
	nc.name = "NewCode"
	nc.pressed.connect(new_code)
	buttons["new_code"] = nc
	EUI.note(host_box, "A new code stops the old one for new players. Everyone with a colony here can still rejoin.")
	claim_box = EUI.vbox(host_box, 2)
	claim_box.name = "Claims"
	claim_box.visible = false
	link_box = EUI.vbox(host_box, 2)
	link_box.name = "Links"
	link_box.visible = false
	stop_button = EUI.button(host_box, "Stop server")
	stop_button.name = "StopServer"
	stop_button.tooltip_text = "Save the world and stop the server. Everyone is disconnected."
	stop_button.pressed.connect(_stop_pressed)
	stop_button.visible = false
	buttons["stop"] = stop_button
	msg_label = EUI.note(col, "")
	msg_label.name = "Message"
	msg_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg_label.custom_minimum_size.x = GameTheme.px(PANEL_ART.x - 20)
	msg_label.visible = false
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_on_view)

## The live session for the UI: Contract's (bound by the title), else main's `net` (an ancestor of `from`);
## null in single player and with --no-mp (Contract.mp_on() is the only gate read).
static func live_session(from: Node):
	if not Contract.mp_on():
		return null
	var s = Contract.session()
	if s != null:
		return s
	var n := from
	for i in 8:
		if n == null:
			break
		if "net" in n:
			var nt = n.get("net")
			return nt if nt != null and is_instance_valid(nt) and nt.has_method("players_info") else null
		n = n.get_parent()
	return null

## The live Players panel in `from`'s tree, or null (skips one already on its way out).
static func find(from: Node):
	if from == null or not from.is_inside_tree():
		return null
	for p in from.get_tree().get_nodes_in_group(GROUP):
		if is_instance_valid(p) and not p.is_queued_for_deletion():
			return p
	return null

## The one Players panel in this tree (the HUD's or the People screen's), made under `owner_node` if none yet.
static func shared(owner_node: Node):
	var p = find(owner_node)
	if p != null:
		return p
	var made = load("res://ui/players_panel.gd").new()
	owner_node.add_child(made)
	return made

# --- Open / close ------------------------------------------------------------------------------------------------

## Open on a session (null = keep the one it has). Rebuilds once now, then only on roster_changed.
func open(s = null) -> void:
	if s != null:
		bind(s)
	_open = true
	root.visible = true
	_ban_ask = -1
	_pact_ask = -1
	_pact_wait.clear()
	_stop_ask = false
	_say("")
	rebuild()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	_ban_ask = -1
	_pact_ask = -1
	_stop_ask = false
	closed.emit()

func is_open() -> bool:
	return _open

## Use this session from now on (connects roster_changed once; a new session drops the old link).
func bind(s) -> void:
	if s == session:
		return
	if session != null and is_instance_valid(session) and session.has_signal("roster_changed") \
			and session.roster_changed.is_connected(_on_roster):
		session.roster_changed.disconnect(_on_roster)
	if session != null and is_instance_valid(session) and session.has_signal("pings_changed") \
			and session.pings_changed.is_connected(_on_pings):
		session.pings_changed.disconnect(_on_pings)
	if session != null and is_instance_valid(session) and session.has_signal("admin_note") \
			and session.admin_note.is_connected(_on_admin_note):
		session.admin_note.disconnect(_on_admin_note)
	session = s
	if session != null and session.has_signal("roster_changed"):
		session.roster_changed.connect(_on_roster)
	if session != null and session.has_signal("pings_changed"):
		session.pings_changed.connect(_on_pings)
	if session != null and session.has_signal("admin_note"):
		session.admin_note.connect(_on_admin_note)

func _on_roster() -> void:
	_late = _open and EUI.held(root)      # a held button keeps its row: _process rebuilds once it is let go
	if _open and not _late:
		rebuild()

## A new ping table (~2 s) while open: the online rows' bars + ms update in place (buttons and hover stay put).
## A row that went online / offline since the last rebuild waits for roster_changed (or the HUD's backstop).
func _on_pings() -> void:
	if not _open:
		return
	ping_updates += 1
	if _place_words() != _places:          # SPACE: somebody's hero left for another planet, or came back
		rebuild()
		return
	for p in infos():
		var h = rows.get(int(p.get("pid", -1)))
		if _part(h, "Ping") != null:
			PingBars.update_cell(_part(h, "Ping"), p, false)
		var gl = _part(list_box.get_node_or_null("Line_%d" % int(p.get("pid", -1))), "Goal")   # lane goal-cards
		if gl != null:
			gl.text = goal_line(_sim(), int(p.get("pid", -1)))

## Esc closes the panel before the game sees the key (main reads Esc in _unhandled_input).
func _input(e: InputEvent) -> void:
	if _open and e is InputEventKey and e.pressed and not e.echo and e.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

## A click on the dim backdrop (outside the panel) closes it.
func _on_backdrop_input(e: InputEvent) -> void:
	if _open and e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		if not panel.get_global_rect().has_point(e.global_position):
			close()

## phone-hud: a phone that is turned gets a new scroll: the line at its top stays the line at its top.
## [the list or the host's part, which of its lines], or [] at the top of the page.
func _place_now() -> Array:
	if page_scroll == null or page_scroll.scroll_vertical <= 0:
		return _place
	for box: Control in [list_box, host_box]:
		for i in box.get_child_count():
			var c := box.get_child(i) as Control
			if c != null and c.is_visible_in_tree() and c.get_global_rect().end.y > page_scroll.global_position.y + 1.0:
				return [box, i]
	return []

func _to_place() -> void:
	var to := _place
	_place = []
	if page_scroll == null or to.is_empty() or to[1] >= (to[0] as Control).get_child_count():
		return
	page_scroll.scroll_vertical = roundi(((to[0] as Control).get_child(to[1]) as Control).global_position.y - _page.global_position.y)

# --- Too little room (lanes gov-phone, phone-tables) ---------------------------------------------------------------

func _on_view() -> void:
	if _open:
		rebuild()

## A phone held upright, or not (then the buttons, texts and widths are the desktop ones again).
func _set_phone(on: bool) -> void:
	phone = on
	if on != (page_scroll != null):
		_set_scroll(on)
	if on:
		page_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		return
	EconPhone.restore(panel.get_child(0))
	GameTheme.set_min(panel, PANEL_ART)

## The list and the host's part in one scroll, under the title and Close; or back where they were built.
func _set_scroll(on: bool) -> void:
	var col := panel.get_child(0)
	if on:
		page_scroll = ScrollContainer.new()
		page_scroll.name = "PageScroll"
		page_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		if not phone:
			page_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS     # there only when needed: the width counts the bar
		col.add_child(page_scroll)
		col.move_child(page_scroll, 1)
		_pad = MarginContainer.new()
		_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pad.add_theme_constant_override(&"margin_right", int(GameTheme.px(BAR_GAP)))
		page_scroll.add_child(_pad)
		_page = EUI.vbox(_pad, 3)
		_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_page.minimum_size_changed.connect(_size_phone)
		WholeRows.watch_deep(_page)
	else:
		WholeRows.release(_page)
	for c: Control in [host_box, list_box]:
		c.get_parent().remove_child(c)
		(_page as Node if on else col).add_child(c)
		(_page as Node if on else col).move_child(c, 0 if on else 1)
	if on:
		msg_label.minimum_size_changed.connect(_size_phone)
		return
	msg_label.minimum_size_changed.disconnect(_size_phone)
	col.remove_child(page_scroll)
	page_scroll.queue_free()
	page_scroll = null
	_pad = null
	_page = null

## Lane phone-tables: a wide window lower than the panel (many players, linked PCs, codes) scrolls what is under the
## title, so the title and Close stay on the screen. Where the panel fits, nothing is different.
func _fit_tall() -> void:
	if not _open or phone:
		return
	var h := panel.get_combined_minimum_size().y
	if page_scroll != null:
		h += _page.get_combined_minimum_size().y - page_scroll.get_combined_minimum_size().y
	var tall := h > root.get_viewport().get_visible_rect().size.y - 2.0 * GameTheme.px(VIEW_GAP_ART)
	if tall != (page_scroll != null):
		_set_scroll(tall)
		_even_names()
		_fit_view()                       # the bar takes a little of the width
	if tall:
		_size_phone()
		WholeRows.note(_page)

## Reflow what the panel shows now to the window's width (after every change of rows or buttons).
func _fit_phone() -> void:
	if not phone:
		return
	var off := EconPhone.put_off
	var k := float(maxi(GameTheme.ui_scale, 1))
	GameTheme.set_min(panel, Vector2(root.get_viewport().get_visible_rect().size.x / k - 2.0 * PHONE_MARGIN, 0))
	var w := panel.custom_minimum_size.x - panel.get_theme_stylebox(&"panel").get_minimum_size().x
	for c: Control in [panel.get_child(0).get_child(0), _page, msg_label]:
		EconPhone.thumbs(c)
		for i in 4:
			if EconPhone.fit(c, w - (page_scroll.get_v_scroll_bar().get_combined_minimum_size().x + GameTheme.px(BAR_GAP) if c == _page else 0.0)) == 0:
				break
	if EconPhone.put_off != off:
		_late = true                      # a row whose button is held folds when it is let go
	_size_phone()
	WholeRows.note(_page)

## The scroll is as tall as what is in it, at most what the window has left.
func _size_phone() -> void:
	if page_scroll == null:
		return
	_pad.add_theme_constant_override(&"margin_right", int(GameTheme.px(BAR_GAP)))     # the ui scale may have changed
	var col := panel.get_child(0) as VBoxContainer
	var sep := float(col.get_theme_constant(&"separation"))
	var room := root.get_viewport().get_visible_rect().size.y - 2.0 * GameTheme.px(PHONE_MARGIN) \
		- panel.get_theme_stylebox(&"panel").get_minimum_size().y - (col.get_child(0) as Control).get_combined_minimum_size().y - sep
	if msg_label.visible:
		room -= msg_label.get_combined_minimum_size().y + sep
	var y := minf(_page.get_combined_minimum_size().y, maxf(room, float(GameTheme.px(60))))
	if absf(page_scroll.custom_minimum_size.y - y) > 0.5:
		page_scroll.custom_minimum_size.y = y

## A part of a row by name, also while the row is wrapped.
static func _part(row, nm: String) -> Node:
	return EconPhone.parts(row).get_node_or_null(nm) if row != null and is_instance_valid(row) else null

# --- Reads -------------------------------------------------------------------------------------------------------

func _live() -> bool:
	return session != null and is_instance_valid(session)

## The admin controls show: session.is_admin() when the session has it (a server's admin client yes, the server's
## own process no), else today's role == "host".
func is_admin() -> bool:
	if not _live():
		return false
	if session.has_method("is_admin"):
		return bool(session.is_admin())
	return String(session.role) == "host"

## Old name of is_admin() (kept for callers).
func is_host() -> bool:
	return is_admin()

## The world runs as a server (session.server_mode(); false for a session without it).
func server_mode() -> bool:
	return _live() and session.has_method("server_mode") and bool(session.server_mode())

## The admin talks to a server over the network: calls return "" at once, the outcome comes as admin_note.
func _remote() -> bool:
	return _live() and String(session.role) == "client"

func infos() -> Array:
	return session.players_info() if _live() else []

static func color_of(info: Dictionary) -> Color:
	return Player.COLORS[posmod(int(info.get("color", 0)), Player.COLORS.size())]

static func name_of(info: Dictionary) -> String:
	var n := String(info.get("name", "")).strip_edges()
	return n if n != "" else "Player %d" % (int(info.get("pid", 0)) + 1)

static func online_count(list: Array) -> int:
	var n := 0
	for p in list:
		if bool(p.get("online", false)):
			n += 1
	return n

# --- Build -------------------------------------------------------------------------------------------------------

func rebuild() -> void:
	_places = _place_words()
	_late = false
	builds += 1
	var was := page_scroll
	var place := _place_now()
	if EconPhone.upright(root) != phone:
		_set_phone(not phone)
		was = null
	var list := infos()
	EUI.clear(list_box)
	rows.clear()
	_pact_seen.clear()
	for k in buttons.keys():
		var ks := String(k)
		if ks.begins_with("kick_") or ks.begins_with("ban_") or ks.begins_with("move_") or ks.begins_with("claim_") \
				or ks.begins_with("link_") or ks.begins_with("unlink_") or ks.begins_with("pact_"):
			buttons.erase(k)
	var host := is_admin()
	var server := server_mode()
	count_label.text = "%d/%d online" % [online_count(list), MAX_PLAYERS]
	_letters_on = false
	for p in list:
		_letters_on = _letters_on or bool(p.get("me", false))
	for k in buttons.keys():
		if String(k).begins_with("letter_"):
			buttons.erase(k)
	for p in list:
		_row(p, host, server)
		if host and _linkable(p, server):
			_pcs(p)
	if phone:
		_drop_slots()
	else:
		_even_actions()
		_even_letters()
		_even_names()
		_fit_view()
	if list.is_empty():
		EUI.note(list_box, "No players yet.")
	host_box.visible = host
	if host:
		code_label.text = String(session.code) if String(session.code) != "" else "(none)"
	_claims(list if host else [])
	_links(list if host else [], server)
	stop_button.visible = host and server and session.has_method("stop_server")
	stop_button.text = "Stop for everyone?" if _stop_ask else "Stop server"
	_fit_phone()
	_fit_tall()
	if not place.is_empty() and page_scroll != was and page_scroll != null:
		_place = place
		if not get_tree().process_frame.is_connected(_to_place):
			get_tree().process_frame.connect(_to_place, CONNECT_ONE_SHOT)    # the new rows have their places by then

## Wrapped rows have no columns to hold in line: the empty places that do it on a wide window go.
func _drop_slots() -> void:
	for h: Node in list_box.get_children():
		for c: Node in h.get_children():
			if String(c.name) in ["LetterSlot", "DealsSlot", "PingSlot"] or (c.name == &"Actions" and c.get_child_count() == 0):
				(c as Control).visible = false

## Link UI for this colony: other players' colonies always; the admin's own (colony 0) only on a server (a normal
## host plays colony 0 on the host PC). Banned colonies get none.
func _linkable(p: Dictionary, server: bool) -> bool:
	if bool(p.get("banned", false)):
		return false
	var own := bool(p.get("host", false)) or bool(p.get("me", false))
	return not own or (server and int(p.get("pid", -1)) == 0)

## The working claim codes: "Claim code for Sam  ABCD-EFGH  [Copy] [Cancel]" plus how to use it.
func _claims(list: Array) -> void:
	EUI.clear(claim_box)
	var any := false
	for p in list:
		var c := String(p.get("claim", ""))
		if c == "" and _remote() and session.has_method("claim_info"):
			c = String(session.claim_info(int(p.get("pid", 0))).get("code", ""))   # an admin client: from admin_info
		if c == "" or bool(p.get("host", false)):
			continue
		if not any:
			EUI.heading(claim_box, "Move to a new PC")
			any = true
		var pid := int(p.get("pid", 0))
		var r := EUI.hbox(claim_box, 4)
		r.name = "Claim_%d" % pid
		EUI.label(r, "Claim code for %s" % name_of(p))
		var cl := EUI.label(r, c)
		cl.name = "ClaimCode"
		EUI.spacer(r)
		var cp := EUI.button(r, "Copy")
		cp.name = "ClaimCopy"
		cp.pressed.connect(copy_claim.bind(pid))
		buttons["claim_copy_%d" % pid] = cp
		var cx := EUI.button(r, "Cancel")
		cx.name = "ClaimCancel"
		cx.tooltip_text = "Stop this claim code. %s's colony stays with their old PC." % name_of(p)
		cx.pressed.connect(cancel_claim.bind(pid))
		buttons["claim_cancel_%d" % pid] = cx
	if any:
		var n := EUI.note(claim_box, "Send it to them privately. On the new PC they type it in Join > \"Moving to a new PC, or adding one?\". "
			+ "It works once, for 24 hours; their old PC can't play that colony after.")
		n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		n.custom_minimum_size.x = GameTheme.px(PANEL_ART.x - 20)
	claim_box.visible = any

## The working link codes: "Link code for Sam  ABCD-EFGH  23 h left  [Copy] [Cancel]" plus how to use it.
func _links(list: Array, server: bool) -> void:
	EUI.clear(link_box)
	var any := false
	if _live() and session.has_method("link_info"):
		var now := int(Time.get_unix_time_from_system())
		for p in list:
			if not _linkable(p, server):
				continue
			var pid := int(p.get("pid", 0))
			var info = session.link_info(pid)
			if not info is Dictionary or String(info.get("code", "")) == "":
				continue
			if not any:
				EUI.heading(link_box, "Add another PC")
				any = true
			var r := EUI.hbox(link_box, 4)
			r.name = "Link_%d" % pid
			EUI.label(r, "Link code for %s" % _whose(p))
			var cl := EUI.label(r, String(info.get("code", "")))
			cl.name = "LinkCode"
			var ex := EUI.note(r, expires_text(int(info.get("expires", 0)), now))
			ex.name = "LinkExpires"
			EUI.spacer(r)
			var cp := EUI.button(r, "Copy")
			cp.name = "LinkCopy"
			cp.pressed.connect(copy_link.bind(pid))
			buttons["link_copy_%d" % pid] = cp
			var cx := EUI.button(r, "Cancel")
			cx.name = "LinkCancel"
			cx.tooltip_text = "Stop this link code. No new PC is added."
			cx.pressed.connect(cancel_link.bind(pid))
			buttons["link_cancel_%d" % pid] = cx
	if any:
		var n := EUI.note(link_box, "Type it on the other PC in Join > \"Moving to a new PC, or adding one?\". It works once, for 24 hours; "
			+ "after that both PCs can play the colony. Send it only to its player.")
		n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		n.custom_minimum_size.x = GameTheme.px(PANEL_ART.x - 20)
	link_box.visible = any

## "23 h left" / "40 min left" / "expired" for a code's expiry (unix seconds; 0 = unknown -> "").
static func expires_text(expires: int, now: int) -> String:
	if expires <= 0:
		return ""
	var left := expires - now
	if left <= 0:
		return "expired"
	if left >= 3600:
		return "%d h left" % ceili(left / 3600.0)
	return "%d min left" % ceili(left / 60.0)

## The colony's PCs under its row (only once it has a linked PC, so one-PC colonies look as before):
## "o PC 1a2b3c4d  linked 2026-12-09  [Remove]" (Remove on linked PCs only). The id shown is the first 8 hex of the key hash, never a key.
func _pcs(p: Dictionary) -> void:
	if not session.has_method("linked_pcs"):
		return
	var pid := int(p.get("pid", 0))
	var pcs = session.linked_pcs(pid)
	if not pcs is Array:
		return
	var any := false
	for pc in pcs:
		if pc is Dictionary and pc_is_linked(pc):
			any = true
	if not any:
		return
	var box := EUI.vbox(list_box, 1)
	box.name = "PCs_%d" % pid
	for pc in pcs:
		if not pc is Dictionary:
			continue
		var id := String(pc.get("id", ""))
		var on := bool(pc.get("online", false))
		var r := EUI.hbox(box, 4)
		r.name = "PC_%s" % short_id(id)
		var pad := Control.new()
		pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GameTheme.set_min(pad, Vector2(SWATCH_ART.x, 0))
		r.add_child(pad)
		r.add_child(dot(on))
		var at := pc_linked_at(pc)
		var when := ("linked " + date_text(at)) if pc_is_linked(pc) and at > 0 else ("linked" if pc_is_linked(pc) else "first PC")
		var l := EUI.note(r, "PC %s  %s" % [short_id(id), when])
		l.name = "PCLabel"
		l.tooltip_text = "Online now" if on else "Offline"
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if not pc_is_linked(pc):
			continue                      # the colony's own PC: Move to a new PC replaces it, Remove never
		var rm := EUI.button(r, "Remove")
		rm.name = "Remove"
		rm.tooltip_text = "This PC can no longer play %s. The other PCs keep it." % (
			"your colony" if bool(p.get("me", false)) else "%s's colony" % name_of(p))
		rm.pressed.connect(remove_pc.bind(pid, id))
		buttons["unlink_%d_%s" % [pid, id]] = rm

## A PC entry was added by a link code (the colony's first PC is not).
static func pc_is_linked(pc: Dictionary) -> bool:
	var v = pc.get("linked")
	if v is bool:
		return v
	return pc_linked_at(pc) > 0

## Unix seconds the PC was linked (0 = unknown / the first PC).
static func pc_linked_at(pc: Dictionary) -> int:
	for k in ["added", "linked"]:
		var v = pc.get(k)
		if (v is int or v is float) and int(v) > 0:
			return int(v)
	return 0

## The short key id shown in the UI: the first 8 characters of the key hash the session gives (never a key).
static func short_id(id: String) -> String:
	return id.substr(0, 8)

## A local calendar date for unix seconds ("2026-12-09").
static func date_text(unix: int) -> String:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return Time.get_date_string_from_unix_time(unix + bias * 60)

## SPACE: "Online", or where that player's hero is while it is not at home: "On Vesta", "On a ship".
func _place_word(pid: int) -> String:
	var u = session.ls.uni if _live() and "ls" in session and session.ls != null and "uni" in session.ls else null
	if u == null or not u.has_method("where"):
		return "Online"
	var at: int = u.where(pid)
	return "Online" if at == 0 else ("On a ship" if at < 0 else "On %s" % u.body_name(at))

## Everybody's place words now: the status column is as wide as the widest one.
func _place_words() -> Array:
	var out: Array = []
	for p in infos():
		if bool(p.get("online", false)):
			out.append(_place_word(int(p.get("pid", 0))))
	return out

## A small round online / offline dot (code-drawn, like the swatch).
static func dot(on: bool) -> Panel:
	var d := Panel.new()
	d.name = "Dot"
	var sb := StyleBoxFlat.new()
	sb.bg_color = EUI.GOOD if on else EUI.MUTED
	sb.set_corner_radius_all(int(GameTheme.px(4)))
	d.add_theme_stylebox_override(&"panel", sb)
	GameTheme.set_min(d, Vector2(6, 6))
	d.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return d

func _whose(p: Dictionary) -> String:
	return "your colony" if bool(p.get("me", false)) else name_of(p)

func _row(p: Dictionary, host: bool, server := false) -> void:
	var pid := int(p.get("pid", 0))
	var on := bool(p.get("online", false))
	var banned := bool(p.get("banned", false))
	var h := EUI.hbox(list_box, 4)
	h.name = "Row_%d" % pid
	rows[pid] = h
	h.add_child(swatch(color_of(p), on))
	var nm := EUI.label(h, name_of(p) + ("  (you)" if bool(p.get("me", false)) else ""))
	nm.name = "Name"
	nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	GameTheme.set_min(nm, Vector2(ROW_NAME_ART, 0))
	var civ := EUI.note(h, String(p.get("civ", "")))
	civ.name = "Civ"
	civ.clip_text = true
	civ.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	GameTheme.set_min(civ, Vector2(ROW_CIV_ART, 0))
	civ.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# polish-1210e: every row fills the same three right-hand columns (ping, status, the host's buttons), so the
	# ping and "Online" sit in one column on every row: the host's row shows "Host" where the others show a ping,
	# an offline row an empty slot of the same width.
	if bool(p.get("host", false)):
		var hm := EUI.heading(h, "Host")
		hm.name = "HostMark"
		hm.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		GameTheme.set_min(hm, Vector2(ping_art(), 0))
	elif on:
		var pc := PingBars.cell(h, p, false)  # bars + "123 ms"
		pc.alignment = BoxContainer.ALIGNMENT_END
		GameTheme.set_min(pc, Vector2(ping_art(), 0))
	else:
		var slot := Control.new()
		slot.name = "PingSlot"
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(slot)
		GameTheme.set_min(slot, Vector2(ping_art(), 0))
	var st := EUI.label(h, "Banned" if banned else (_place_word(pid) if on else "Offline"))
	st.name = "Status"
	st.add_theme_color_override(&"font_color", EUI.BAD if banned else (EUI.GOOD if on else EUI.MUTED))
	GameTheme.set_min(st, Vector2(_status_art(st, _places), 0))
	var line := _under(p)
	if _letters_on:
		_letter_button(line if line != null else h, p)   # lane pacts-2: at the end of the line under the row when there is one
	if not host:
		return
	# polish-1210c: the host's buttons sit in one right-aligned box, so a row's ping + status can be held in line with
	# the other rows while its Move / Link buttons step aside for "Ban for good?" (_ban_asking keeps the box's width).
	# polish-1210e: every row gets the box (empty where there are no buttons); rebuild() gives them all one width.
	var acts := EUI.hbox(h, 4)
	acts.name = "Actions"
	acts.alignment = BoxContainer.ALIGNMENT_END
	if banned:
		return
	var own := bool(p.get("host", false)) or bool(p.get("me", false)) or (server and pid == 0)   # colony 0: never kicked
	if own and not _linkable(p, server):
		return
	if own:
		_link_button(acts, p)             # a server's admin links another PC to their own colony 0
		return
	if on:
		var k := EUI.button(acts, "Kick")
		k.name = "Kick"
		k.tooltip_text = "Remove %s now. Their colony stays and they can rejoin." % name_of(p)
		k.pressed.connect(kick_player.bind(pid))
		buttons["kick_%d" % pid] = k
	if session.has_method("new_claim"):
		# lane simp-c item 7: the same words as the joiner's "Moving to a new PC, or adding one?" on the Multiplayer page
		var mv := EUI.button(acts, "Move to a new PC")   # hidden while this row asks "Ban for good?" (_ban_asking)
		mv.name = "Move"
		mv.tooltip_text = "%s is on a new PC or lost their save? Make a one-time claim code that moves their colony there. Their old PC can't play it after." % name_of(p)
		mv.pressed.connect(move_player.bind(pid))
		buttons["move_%d" % pid] = mv
	_link_button(acts, p)
	var b := EUI.button(acts, "Ban")
	b.name = "Ban"
	b.tooltip_text = "Remove %s and never let them back in. Their colony stays." % name_of(p)
	b.pressed.connect(_ban_pressed.bind(pid))
	buttons["ban_%d" % pid] = b
	if _ban_ask == pid:
		_ban_asking(pid, true)            # a rebuild mid-ask (roster / pings) keeps the ask and the row's width

## lane letters-ui: "Write letter" on every OTHER player's row (not banned); my own row (and a banned one) gets an
## empty slot of the same width so the columns stay in line. Only when I play in this world (a row is mine).
## lane pacts-2: it stands on the line under the row in a game (the row with the host's four buttons is wide enough).
func _letter_button(h: HBoxContainer, p: Dictionary) -> void:
	var pid := int(p.get("pid", 0))
	if bool(p.get("me", false)) or bool(p.get("banned", false)):
		var slot := Control.new()
		slot.name = "LetterSlot"
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(slot)
		var ds := Control.new()
		ds.name = "DealsSlot"
		ds.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(ds)
		return
	if not (_has_colony(_me()) and _has_colony(pid)):       # lane space2: a courier walks from colony to colony
		var ls := Control.new()
		ls.name = "LetterSlot"
		ls.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(ls)
	else:
		_write_button(h, p, pid)
	var db := EUI.button(h, "Deals")            # civs-b2: the Diplomacy desk, open at this player
	db.name = "Deals"
	db.tooltip_text = "Letters, trade deals, peace and alliance with %s." % name_of(p)
	db.pressed.connect(_deals_pressed.bind(pid))
	buttons["deals_%d" % pid] = db

func _has_colony(pid: int) -> bool:
	var s = _sim()
	return s == null or not "players" in s or pid < 0 or pid >= s.players.size() or s.players[pid].colony != null

func _write_button(h: HBoxContainer, p: Dictionary, pid: int) -> void:
	var b := EUI.button(h, "Letter")            # short: with Deals beside it the host's widest row must stay inside 640 art px
	b.name = "Letter"
	b.tooltip_text = "Write to %s. A courier from your colony walks it over." % name_of(p)
	b.pressed.connect(_write_pressed.bind(pid))
	buttons["letter_%d" % pid] = b

func _deals_pressed(pid: int) -> void:
	if is_inside_tree():
		get_tree().call_group(&"letters_ui", &"open_deals", pid)

func _write_pressed(pid: int) -> void:
	write_letter.emit(pid)
	if is_inside_tree():
		get_tree().call_group(&"letters_ui", &"open_write", pid)

## lane letters-ui: the letter slots get the button's width (once per rebuild, never per frame).
func _even_letters() -> void:
	_even(["Letter", "LetterSlot"])
	_even(["Deals", "DealsSlot"])

func _even(names: Array) -> void:
	var w := 0.0
	var cells: Array = []
	for pid in rows:
		var h = rows[pid]
		if h == null or not is_instance_valid(h):
			continue
		for nm in names:
			if (h as Node).has_node(nm):
				var c := (h as Node).get_node(nm) as Control
				cells.append(c)
				w = maxf(w, c.get_combined_minimum_size().x)
	var art := ceilf(w / float(maxi(GameTheme.ui_scale, 1)))
	for c: Control in cells:
		GameTheme.set_min(c, Vector2(art, 15 if c is Button else 0))

## lane pacts-2: the name and house name columns are as wide as the widest one in the list needs (within limits), so
## no usual name is cut and the panel is never wider than it has to be. Once per rebuild, never per frame.
func _even_names() -> void:
	for col in [["Name", ROW_NAME_ART, ROW_NAME_MAX], ["Civ", ROW_CIV_ART, ROW_CIV_MAX]]:
		var w := float(col[1])
		for pid in rows:
			w = maxf(w, text_art(rows[pid].get_node(String(col[0]))))
		for pid in rows:
			GameTheme.set_min(rows[pid].get_node(String(col[0])), Vector2(minf(w, float(col[2])), 0))

## ui-left 6: with every host button (and a guest's long names) the rows could ask for more than the screen has, and the
## window ran off its right edge at 1280x720. What is too much comes off the name columns (a cut name ends in "..."):
## first down to their usual width, then to the least that still reads (short names need less than that, so they give
## their empty room before a house name is cut). The same on every row.
const VIEW_GAP_ART := 1.0              # art px left free on each side when the window needs all the width
const ROW_NAME_MIN := 64
const ROW_CIV_MIN := 40
func _fit_view() -> void:
	if rows.is_empty() or root.size.x <= 0.0:
		return
	var k := float(maxi(GameTheme.ui_scale, 1))
	var room := root.size.x / k - 2.0 * VIEW_GAP_ART
	var longest := 0.0
	for pid in rows:
		longest = maxf(longest, text_art(rows[pid].get_node("Name")))
	for col in [["Name", ROW_NAME_ART], ["Civ", ROW_CIV_ART], ["Name", minf(ROW_NAME_MIN, longest)], ["Civ", ROW_CIV_MIN]]:
		var over := ceilf(panel.get_combined_minimum_size().x / k - room)
		if over <= 0.0:
			return
		for pid in rows:
			var l := rows[pid].get_node(String(col[0])) as Label
			var now := l.custom_minimum_size.x / k
			GameTheme.set_min(l, Vector2(minf(now, maxf(float(col[1]), now - over)), 0))
	if panel.get_combined_minimum_size().x / k > room and _split_actions():
		_even_names()                     # the names get their width back
		_fit_view()

## Lane phone-tables: at 1024x768 a host's four buttons made every row wider than the window even with the names cut, and
## Close was off the screen. Then the buttons of every row stand on a line of their own under it. False: they already do.
func _split_actions() -> bool:
	var moved := false
	for pid in rows:
		var h := rows[pid] as Node
		if not h.has_node("Actions"):
			continue
		var a := h.get_node("Actions") as Control
		moved = true
		h.remove_child(a)
		if a.get_child_count() == 0:
			a.queue_free()
			continue
		var line := EUI.hbox(list_box, 4)
		line.name = "Buttons_%d" % int(pid)
		list_box.move_child(line, h.get_index() + 1)
		line.add_child(a)
		a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return moved

## The width a label's words need, in art px (+1).
static func text_art(l: Label) -> float:
	var f := l.get_theme_font(&"font")
	if f == null:
		return 0.0
	var w := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
	return ceilf(w / float(maxi(GameTheme.ui_scale, 1))) + 1.0

## The ping column's width in art px: a full ping cell (3 bars, the box gap, "999 ms").
static func ping_art() -> float:
	return PingBars.ART.x + 2.0 + float(PingBars.MS_ART)

## The status column's width in art px: the widest of Online / Offline / Banned in this label's font (+1).
static func _status_art(st: Label, more: Array = []) -> float:
	var f := st.get_theme_font(&"font")
	var fs := st.get_theme_font_size(&"font_size")
	var w := 0.0
	if f != null:
		for word in ["Online", "Offline", "Banned"] + more:
			w = maxf(w, f.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	return ceilf(w / float(maxi(GameTheme.ui_scale, 1))) + 1.0

## polish-1210e: every row's button box gets the widest box's width (all of its buttons shown), so the status and
## ping columns line up on every row, the host's own and banned rows included. Once per rebuild, never per frame.
func _even_actions() -> void:
	var w := 0.0
	var boxes: Array = []
	for pid in rows:
		var h = rows[pid]
		if h != null and is_instance_valid(h) and (h as Node).has_node("Actions"):
			var a := (h as Node).get_node("Actions") as Control
			boxes.append(a)
			w = maxf(w, a.get_combined_minimum_size().x)
	_acts_art = ceilf(w / float(maxi(GameTheme.ui_scale, 1)))
	for a: Control in boxes:
		GameTheme.set_min(a, Vector2(_acts_art, 0))

func _link_button(h: HBoxContainer, p: Dictionary) -> void:
	if not session.has_method("new_link"):
		return
	var pid := int(p.get("pid", 0))
	var lk := EUI.button(h, "Add another PC")      # lane simp-c item 7: was "Link another PC" (adds a PC; nothing moves)
	lk.name = "Link"
	lk.tooltip_text = "Make a one-time link code that lets another PC play %s too. Both PCs keep playing it." % (
		"your colony" if bool(p.get("me", false)) else "%s's colony" % name_of(p))
	lk.pressed.connect(link_pc.bind(pid))
	buttons["link_%d" % pid] = lk

## The line under a row (in a game only): the player's goal on the left (lane goal-cards), what stands between them
## and me on the right (lane pacts: the state in words, then its buttons). null when there is no game to tell of.
func _under(p: Dictionary) -> HBoxContainer:
	var pid := int(p.get("pid", 0))
	var gtext := goal_line(_sim(), pid)
	if gtext == "":
		return null
	var h := EUI.hbox(list_box, 4)
	h.name = "Line_%d" % pid
	var g := EUI.note(h, gtext)
	g.name = "Goal"
	g.clip_text = true
	g.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(g, Vector2(maxf(text_art(g), ROW_NAME_ART), 0))
	var st := EUI.label(h, "")
	st.name = "Pact"
	var bx := EUI.hbox(h, 4)
	bx.name = "PactButtons"
	_fill_pact(p)
	return h

# --- Pacts (lane pacts) --------------------------------------------------------------------------------------------

## What the line of player `pid` says and offers to player `me` right now. Reads only.
## {} = nothing to show (single player, PvP off, my own row, a player who has neither a colony nor soldiers anywhere), else
## {"text", "tone" (1 good, -1 bad, 0 plain), "buttons": [[words, op, kind], ...]}.
## `banned` = he may not come back: a pact that stands can still be broken, nothing new is offered.
static func pact_view(s, me: int, pid: int, banned := false) -> Dictionary:
	if s == null or me < 0 or pid < 0 or me == pid or me >= s.players.size() or pid >= s.players.size():
		return {}
	var r = s.relations
	if r == null or not r.pvp_on():
		return {}
	var here = s
	if r.lead != null:                    # another planet: the same line as at home
		s = r.lead
		r = s.relations
	if not r.may_deal(me, pid):
		return {}
	var apart: bool = not r.live(me) or not r.live(pid)      # one of us has towns on other planets only: no shield at home counts
	var safe: bool = not apart and (r.protected(me, s.tick) or r.protected(pid, s.tick))
	var war: bool = s.tick >= r.armed_at if apart else r.pair_war(me, pid, s.tick)
	var afar: bool = r.foes_afar(me, pid)                    # they fight on another planet, or, seen from one, at home
	if here != s and ((here.relations.live(me) and here.relations.live(pid)) or here.relations.came_pair(me, pid)):      # both are on this planet: its shields count, not home's
		afar = afar or (war and not safe and not apart)
		safe = here.relations.protected(me, here.tick) or here.relations.protected(pid, here.tick)
		war = here.relations.pair_war(me, pid, here.tick)
	var k: int = r.pact_of(me, pid)
	var left: int = r.pact_left(me, pid, s.tick)
	if banned and k == Rel.PACT_NONE:
		return {}
	var text := "At war"
	var tone := -1
	if k != Rel.PACT_NONE:
		text = "Allies" if k == Rel.PACT_ALLY else "Peace"
		tone = 1
		if left > 0:
			text = "%s ends in %s" % ["Alliance" if k == Rel.PACT_ALLY else "Peace", Contract.game_span(left)]
			tone = -1
	elif not war or safe:
		text = "Protected"
		tone = 0
		if afar:                          # the shield is this planet's: they fight on another one, and the offer below ends that
			text = "At war on another planet"
			tone = -1
	var theirs: int = Rel.PACT_NONE if banned else r.offer_of(pid, me)
	var mine: int = Rel.PACT_NONE if banned else r.offer_of(me, pid)
	var btn: Array = []
	if theirs != Rel.PACT_NONE:
		text += ", offers %s" % ("an alliance" if theirs == Rel.PACT_ALLY else "peace")
		btn = [["Accept", "accept", theirs], ["Decline", "decline", theirs]]
	elif mine != Rel.PACT_NONE:
		text += ", you offered %s" % ("an alliance" if mine == Rel.PACT_ALLY else "peace")
		btn = [["Take back", "withdraw", mine]]
	elif not banned:
		# Peace is offered where there is a fight to end (at war, or a pact running out), never to somebody who cannot
		# be attacked now: "Protected" with "Offer peace" beside it said nothing (playfix-1222). But a fight of theirs on
		# another planet can be ended from any screen, protected on this one or not.
		if left > 0 or (k == Rel.PACT_NONE and ((war and not safe) or afar)):
			btn.append(["Offer peace", "offer", Rel.PACT_PEACE])
		if k != Rel.PACT_ALLY or left > 0:
			btn.append(["Offer alliance", "offer", Rel.PACT_ALLY])
	if k != Rel.PACT_NONE and left == 0:
		btn.append(["Break", "break", k])
	var out := {"text": text, "tone": tone, "buttons": btn}
	if mine != Rel.PACT_NONE and theirs == Rel.PACT_NONE and r.offer_rests(me, pid):
		out["wait"] = true                # they are offline: my offer's clock stands still
	return out


func _me() -> int:
	for p in infos():
		if bool(p.get("me", false)):
			return int(p.get("pid", -1))
	return -1

## Brings one line up to date: the words in place, the buttons only when they changed.
func _fill_pact(p: Dictionary, me: int = -2) -> void:
	var pid := int(p.get("pid", -1))
	var h = list_box.get_node_or_null("Line_%d" % pid)
	if h == null:
		return
	var v := pact_view(_sim(), _me() if me == -2 else me, pid, bool(p.get("banned", false)))
	v["on"] = bool(p.get("online", false))
	v["ask"] = _pact_ask == pid
	v["rest"] = _pact_wait.has(pid)
	var was: Dictionary = _pact_seen.get(pid, {})
	if was == v or (was.get("buttons") != v.get("buttons") and EUI.held(_part(h, "PactButtons"))):
		return
	if was.get("buttons") != v.get("buttons"):
		_pact_wait.erase(pid)
		v["rest"] = false
		if _pact_ask == pid:
			_pact_ask = -1
			v["ask"] = false
	_pact_seen[pid] = v
	var st: Label = _part(h, "Pact")
	st.text = break_does() if v["ask"] else "Your offer waits until %s is back" % name_of(p) if v.has("wait") else String(v.get("text", ""))
	st.visible = st.text != ""
	st.add_theme_color_override(&"font_color", EUI.BAD if v["ask"] else [EUI.MUTED, EUI.GOOD, EUI.BAD][int(v.get("tone", 0))])
	var bx: Control = _part(h, "PactButtons")
	if was.get("buttons") != v.get("buttons"):
		EUI.clear(bx)
		for op in ["offer_1", "offer_2", "accept", "decline", "withdraw", "break"]:
			buttons.erase("pact_%s_%d" % [op, pid])
		for row in v.get("buttons", []):
			var op := String(row[1])
			var b := EUI.button(bx, String(row[0]))
			b.pressed.connect(_pact_pressed.bind(pid, op, int(row[2])))
			buttons["pact_%s_%d" % [op + ("_%d" % int(row[2]) if op == "offer" else ""), pid]] = b
	bx.visible = bx.get_child_count() > 0
	for row in v.get("buttons", []):
		var op := String(row[1])
		var b: Button = buttons["pact_%s_%d" % [op + ("_%d" % int(row[2]) if op == "offer" else ""), pid]]
		var away := pact_away(op, bool(v["on"]))
		b.disabled = v["rest"]
		b.tooltip_text = _pact_tip(op, int(row[2]), name_of(p), away)
		if op == "break":
			b.text = "Break it?" if v["ask"] else "Break"

## An offer to a player who is away: the sim keeps it (relations.gd pact), its day starts when they are back. The button
## is on and says so (the Diplomacy desk too).
const AWAY_WAITS := "They are away. Your offer waits until they are back."

static func pact_away(op: String, on: bool) -> bool:
	return op == "offer" and not on

## What breaking a pact does, in one line, while the button asks "Break it?" (the Diplomacy desk says it too).
static func break_does() -> String:
	return "In %s you can fight again. Everyone hears it." % Contract.game_span(Rel.PACT_NOTICE_TICKS)

static func _pact_tip(op: String, kind: int, who: String, away: bool) -> String:
	var what := "An alliance: you can't harm each other, and your gates open to each other's soldiers." \
		if kind == Rel.PACT_ALLY else "Peace: you can't harm each other. Gates stay shut."
	match op:
		"offer":
			return "%s %s" % [what, AWAY_WAITS if away else "The offer stands for 1 day."]
		"accept":
			return what
		"decline":
			return "Turn the offer down."
		"withdraw":
			return "Take your offer back."
	return "Everyone hears it. It still holds for 1 more day, then you can fight again."

## A pact button: sent as my command; the line changes when the sim has run it. Break asks once more first.
func _pact_pressed(pid: int, op: String, kind: int) -> void:
	var s = _sim()
	if s == null:
		return
	if op == "break" and _pact_ask != pid:
		_pact_ask = pid
	else:
		_pact_ask = -1
		_pact_wait[pid] = PACT_WAIT_S
		s.enqueue(Commands.pact(int(s.tick), pid, op, Rel.PACT_KINDS[kind]))
	refresh_pacts()

func refresh_pacts() -> void:
	var list := infos()
	var me := -1
	for p in list:
		if bool(p.get("me", false)):
			me = int(p.get("pid", -1))
	var was := _pact_seen.hash() if phone else 0
	for p in list:
		_fill_pact(p, me)
	if phone and _pact_seen.hash() != was:
		_fit_phone()

func _process(d: float) -> void:
	if not _open:
		return
	if _late:
		_on_roster()
	_pact_t += d
	if _pact_t < PACT_S:
		return
	for pid in _pact_wait.keys():
		_pact_wait[pid] = float(_pact_wait[pid]) - _pact_t
		if _pact_wait[pid] <= 0.0:
			_pact_wait.erase(pid)
	_pact_t = 0.0
	refresh_pacts()

## Lane goal-cards: one player's goal line ("Goal: Iron age, 2 done"; "" without a sim or that player).
static func goal_line(s, pid: int) -> String:
	if s == null or pid < 0 or pid >= s.players.size():
		return ""
	var g = s.players[pid].goals
	return "    Goal: %s, %d done" % ["none" if g.active == "" else Goals.name_of(g.active), g.done.size()]

func _sim():
	return session.ls.sim if session != null and "ls" in session and session.ls != null else null

## A small code-drawn colour square with the ink outline (dimmed when the player is offline).
static func swatch(c: Color, on: bool = true) -> Panel:
	var sw := Panel.new()
	sw.name = "Swatch"
	var sb := StyleBoxFlat.new()
	sb.bg_color = c
	sb.border_color = GameTheme.INK
	sb.set_border_width_all(maxi(1, int(GameTheme.px(1))))
	sb.set_corner_radius_all(int(GameTheme.px(2)))
	sw.add_theme_stylebox_override(&"panel", sb)
	GameTheme.set_min(sw, SWATCH_ART)
	sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not on:
		sw.modulate.a = 0.4
	return sw

# --- Host actions ------------------------------------------------------------------------------------------------

func kick_player(pid: int) -> String:
	if not is_admin():
		return _say("Only the host can remove players.")
	var who := _name_of_pid(pid)
	removed_pids[pid] = true
	removing.emit(pid)
	_asked["kick"] = pid
	var err := String(session.kick(pid))
	if err != "":
		removed_pids.erase(pid)
		kept.emit(pid)
		return _say(friendly(err, who))
	_say("%s was removed. Their colony stays; they can rejoin." % who)
	return ""

func _ban_pressed(pid: int) -> void:
	if _ban_ask != pid:
		_ban_asking(_ban_ask, false)      # an earlier ask on another row goes back to plain "Ban"
		_ban_ask = pid
		_ban_asking(pid, true)
		_fit_phone()
		_say("Press again to ban %s for good. Their colony stays." % _name_of_pid(pid))   # (never the last action's line)
		return
	ban_player(pid)

## One row's ban ask on or off: the button reads "Ban for good?" and that row's Move / Link buttons step aside so the
## wider button doesn't squeeze the house name out of the row. polish-1210c: the row's button box keeps the width it
## had with every button shown (measured before they step aside), so its ping + Online stay in line with the other rows.
## Runs on a press or a rebuild only, never per frame.
func _ban_asking(pid: int, on: bool) -> void:
	var b: Button = buttons.get("ban_%d" % pid)
	if b != null:
		var acts := b.get_parent() as Control
		if acts != null and acts.name == "Actions":
			if on and acts.custom_minimum_size.x <= 0.0:
				acts.custom_minimum_size.x = acts.get_combined_minimum_size().x   # Move / Link still shown, "Ban"
			elif not on:
				GameTheme.set_min(acts, Vector2(_acts_art, 0))   # back to the column width every row shares
		b.text = "Ban for good?" if on else "Ban"
	for k in ["move_%d" % pid, "link_%d" % pid]:
		var o: Button = buttons.get(k)
		if o != null:
			o.visible = not on

func ban_player(pid: int) -> String:
	_ban_ask = -1
	if not is_admin():
		return _say("Only the host can ban players.")
	var who := _name_of_pid(pid)
	removed_pids[pid] = true
	removing.emit(pid)
	_asked["ban"] = pid
	_ban_code = String(session.code)
	var err := String(session.ban(pid))
	if err != "":
		removed_pids.erase(pid)
		kept.emit(pid)
		return _say(friendly(err, who))
	_say(_ban_line(who))
	if _open:
		rebuild()                          # the session emits roster_changed too; this covers a quiet fake
	return ""

## What a ban did. When it also changed the invite code, a friend who never joined holds a dead one, so the line gives
## the new code (lane ui-words). Players who have a colony here rejoin without it.
func _ban_line(who: String) -> String:
	var line := "%s is banned from this world. Their colony stays." % who
	var now := String(session.code) if _live() else ""
	if _ban_code != "" and now != "" and now != _ban_code:
		line += " The invite code changed too. Friends who have not joined yet need the new one: %s." % now
	return line

## Move to a new PC: a new one-time claim code for this colony (the old one stops), shown under the invite code.
func move_player(pid: int) -> String:
	if not is_admin() or not session.has_method("new_claim"):
		return _say("Only the host can move a colony.")
	var who := _name_of_pid(pid)
	_asked["new_claim"] = pid
	var err := String(session.new_claim(pid))
	if err != "":
		return _say(friendly(err, who))
	if _open:
		rebuild()                          # the session emits roster_changed too; this covers a quiet fake
	if _remote():
		return _say("Making a claim code for %s..." % who)    # the server's answer comes as admin_note
	return _say(_claim_made(pid))

func _claim_made(pid: int) -> String:
	return "Claim code for %s: %s. Send it to them privately." % [_name_of_pid(pid), claim_of(pid)]

func claim_of(pid: int) -> String:
	if not is_admin() or not session.has_method("claim_info"):
		return ""
	return String(session.claim_info(pid).get("code", ""))

func copy_claim(pid: int) -> void:
	var c := claim_of(pid)
	if c == "":
		return
	DisplayServer.clipboard_set(c)
	_say("Claim code copied. Send it only to %s." % _name_of_pid(pid))

func cancel_claim(pid: int) -> String:
	if not is_admin() or not session.has_method("cancel_claim"):
		return _say("Only the host can move a colony.")
	_asked["cancel_claim"] = pid
	var err := String(session.cancel_claim(pid))
	if err != "":
		return _say(err)
	if _open:
		rebuild()
	return _say("Claim code for %s cancelled." % _name_of_pid(pid))

func new_code() -> String:
	if not is_admin():
		return _say("Only the host can make a new invite code.")
	var c := String(session.rotate_code())
	if c == "" and _remote():
		_asked["rotate_code"] = -1
		_say("Asking the server for a new invite code...")    # the new code comes with admin_note
		return ""
	code_label.text = c
	_say("New invite code %s. The old code no longer lets new players in." % c)
	return c

func copy_code() -> void:
	if not is_admin() or String(session.code) == "":
		return
	DisplayServer.clipboard_set(String(session.code))
	_say("Invite code copied. Send it to your friends.")

# --- Add another PC (link) / linked PCs / Stop server (server mode) ------------------------------------------------

## Add another PC: a one-time link code that adds a PC to this colony (both keep playing it), shown under the
## invite code. A refusal (e.g. the host's own colony on a normal host) is said, not hidden.
func link_pc(pid: int) -> String:
	if not is_admin() or not session.has_method("new_link"):
		return _say("Only the host can add another PC.")
	var who := _name_of_pid(pid)
	_asked["new_link"] = pid
	var err := String(session.new_link(pid))
	if err != "":
		return _say(friendly(err, who))
	if _open:
		rebuild()                          # the session emits roster_changed too; this covers a quiet fake
	if _remote() or link_of(pid) == "":
		return _say("Making a link code for %s..." % who)
	return _say(_link_made(pid))

func _link_made(pid: int) -> String:
	return "Link code for %s: %s. Type it on the other PC in Join > \"Moving to a new PC, or adding one?\"." % [
		_name_of_pid(pid), link_of(pid)]

func link_of(pid: int) -> String:
	if not is_admin() or not session.has_method("link_info"):
		return ""
	var info = session.link_info(pid)
	return String(info.get("code", "")) if info is Dictionary else ""

func copy_link(pid: int) -> void:
	var c := link_of(pid)
	if c == "":
		return
	DisplayServer.clipboard_set(c)
	_say("Link code copied. Send it only to %s." % _name_of_pid(pid))

func cancel_link(pid: int) -> String:
	if not is_admin() or not session.has_method("cancel_link"):
		return _say("Only the host can add another PC.")
	_asked["cancel_link"] = pid
	var err := String(session.cancel_link(pid))
	if err != "":
		return _say(err)
	if _open:
		rebuild()
	return _say("Link code for %s cancelled." % _name_of_pid(pid))

## Remove: that PC (key) can no longer play this colony; the colony and its other PCs stay.
func remove_pc(pid: int, id: String) -> String:
	if not is_admin() or not session.has_method("unlink"):
		return _say("Only the host can remove a PC.")
	_asked["unlink"] = pid
	var err := String(session.unlink(pid, id))
	if err != "":
		return _say(friendly(err, _name_of_pid(pid)))
	if _open:
		rebuild()
	return _say("PC %s can no longer play %s's colony." % [short_id(id), _name_of_pid(pid)])

func _stop_pressed() -> void:
	if not _stop_ask:
		_stop_ask = true
		stop_button.text = "Stop for everyone?"
		_say("")                                   # the last action's line would read as this one's
		return
	stop_server()

## Stop server (the admin of a server): the server saves the world, tells everyone and quits.
func stop_server() -> String:
	_stop_ask = false
	stop_button.text = "Stop server"
	if not is_admin() or not server_mode() or not session.has_method("stop_server"):
		return _say("Only the host can stop the server.")
	_asked["stop"] = -1
	var err := String(session.stop_server())
	if err != "":
		return _say(err)
	return _say("Stopping the server. It saves the world first, then everyone is disconnected.")

## An admin client's outcome from the server (admin_result): the line in friendly words, the rows rebuilt.
func _on_admin_note(op, why) -> void:
	var o := String(op)
	var w := String(why)
	var pid := int(_asked.get(o, -1))
	_asked.erase(o)
	if w != "" and (o == "kick" or o == "ban") and pid >= 0:
		removed_pids.erase(pid)
		kept.emit(pid)
	if _open:
		rebuild()
	_say(note_text(o, w, pid))

## admin_note(op, why) in friendly words ("" why = it was done).
func note_text(op: String, why: String, pid := -1) -> String:
	var who := _name_of_pid(pid) if pid >= 0 else "That player"
	if why != "":
		return friendly(why, who)
	match op:
		"kick":
			return "%s was removed. Their colony stays; they can rejoin." % who
		"ban":
			return _ban_line(who)
		"rotate_code":
			return "New invite code %s. The old code no longer lets new players in." % String(session.code) if _live() \
				else "New invite code made."
		"new_claim":
			return _claim_made(pid) if pid >= 0 and claim_of(pid) != "" else "Claim code made."
		"cancel_claim":
			return "Claim code for %s cancelled." % who
		"new_link":
			return _link_made(pid) if pid >= 0 and link_of(pid) != "" else "Link code made."
		"cancel_link":
			return "Link code for %s cancelled." % who
		"unlink":
			return "That PC can no longer play %s's colony." % who
		"stop":
			return "The server is stopping. It saves the world first."
	return "Done."

## The session's refusal in friendly words (unknown texts pass through as they are).
static func friendly(err: String, who: String) -> String:
	match err:
		"That player is not here.":
			return "%s is not online right now, so there is nothing to kick. Use Ban to keep them out." % who
		"No player key is known for that colony.":
			return "%s has not joined from a game yet, so they can't be banned." % who
		"The host cannot remove themselves.", "The host cannot ban themselves.":
			return "You are the host: you can't remove yourself."
	return err

func _name_of_pid(pid: int) -> String:
	for p in infos():
		if int(p.get("pid", -1)) == pid:
			return name_of(p)
	return "Player %d" % (pid + 1)

func _say(t: String) -> String:
	msg_label.text = t
	msg_label.visible = t != ""
	_size_phone()
	return t
