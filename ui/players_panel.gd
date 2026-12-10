extends CanvasLayer
## Multiplayer: the Players panel (lane mp-ui-s4). One row per player with a colony in this world: their colour
## swatch (Player.COLORS[info.color]), name, civ, online / offline, "(you)" and a Host marker. The host also gets
## Kick (online players), Ban (asks once more first), "Move to new PC" (a one-time claim code for that colony, shown
## under the invite code with Copy and Cancel, to send to the friend privately) and the invite code with Copy and
## "New invite code".
## Opens from the People screen's "Players" button and from the HUD's "<n>/6 online" chip (multiplayer only).
## The session is duck-typed (net/session.gd, or a fake in tests and tools/mp_ui_shots.gd): players_info(),
## signal roster_changed, vars role / code, funcs kick(pid) / ban(pid) -> "" or why not, rotate_code() -> code;
## optional new_claim(pid) / cancel_claim(pid) -> "" or why not, claim_info(pid) -> {code, expires} (info.claim).
## Cost: closed = nothing (hidden, not connected). Open = rows rebuilt only on roster_changed (never per frame).

signal closed
signal removing(pid: int)           # the host is kicking / banning this player from here (sent BEFORE the call:
                                    # the session emits roster_changed inside kick(), and the HUD's toast says why)
signal kept(pid: int)               # ...and the session refused it after all

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Player = preload("res://sim/player.gd")
const Contract = preload("res://ui/contract.gd")
const PingBars = preload("res://ui/ping_bars.gd")
const Goals = preload("res://sim/goals.gd")   # lane goal-cards: each row's goal line

const GROUP := &"players_panel"     # one panel per game: the HUD chip and the People screen share it
const MAX_PLAYERS := 6
const PANEL_ART := Vector2(330, 0)
const SWATCH_ART := Vector2(10, 10)
const ROW_NAME_ART := 96

static var removed_pids := {}       # pids the host kicked / banned from a Players panel (the HUD's "was removed by
                                    # the host" toast; set BEFORE the call: kick() emits roster_changed inside)
var session                          # the live session (see above), or null
var root: Control
var panel: PanelContainer
var count_label: Label
var list_box: VBoxContainer
var host_box: VBoxContainer          # host only: the invite code row
var code_label: Label
var claim_box: VBoxContainer         # host only: the working claim codes (Move to new PC), hidden when none
var msg_label: Label                 # the last action's result, in friendly words
var rows := {}                       # pid -> the row's HBoxContainer (tests read these)
var buttons := {}                    # "kick_<pid>" / "ban_<pid>" / "move_<pid>" / "claim_copy_<pid>" /
                                     # "claim_cancel_<pid>" / "copy" / "new_code" -> Button
var builds := 0                      # how many times the rows were rebuilt (tests: never per frame)
var ping_updates := 0                # in-place ping refreshes (tests: no rebuild on a ping table)
var _open := false
var _ban_ask := -1                   # pid whose Ban button asks "Ban for good?" (second press bans)

func _init() -> void:
	layer = 12
	add_to_group(GROUP)
	root = Control.new()
	root.name = "PlayersRoot"
	GameTheme.apply(root)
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
	msg_label = EUI.note(col, "")
	msg_label.name = "Message"
	msg_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg_label.custom_minimum_size.x = GameTheme.px(PANEL_ART.x - 20)
	msg_label.visible = false
	root.visible = false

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
	_say("")
	rebuild()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	_ban_ask = -1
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
	session = s
	if session != null and session.has_signal("roster_changed"):
		session.roster_changed.connect(_on_roster)
	if session != null and session.has_signal("pings_changed"):
		session.pings_changed.connect(_on_pings)

func _on_roster() -> void:
	if _open:
		rebuild()

## A new ping table (~2 s) while open: the online rows' bars + ms update in place (buttons and hover stay put).
## A row that went online / offline since the last rebuild waits for roster_changed (or the HUD's backstop).
func _on_pings() -> void:
	if not _open:
		return
	ping_updates += 1
	for p in infos():
		var h = rows.get(int(p.get("pid", -1)))
		if h != null and is_instance_valid(h) and h.has_node("Ping"):
			PingBars.update_cell(h.get_node("Ping"), p, false)
		var gl = list_box.get_node_or_null("Goal_%d" % int(p.get("pid", -1)))   # lane goal-cards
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

# --- Reads -------------------------------------------------------------------------------------------------------

func _live() -> bool:
	return session != null and is_instance_valid(session)

func is_host() -> bool:
	return _live() and String(session.role) == "host"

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
	builds += 1
	var list := infos()
	EUI.clear(list_box)
	rows.clear()
	for k in buttons.keys():
		if String(k).begins_with("kick_") or String(k).begins_with("ban_") or String(k).begins_with("move_") \
				or String(k).begins_with("claim_"):
			buttons.erase(k)
	var host := is_host()
	count_label.text = "%d/%d online" % [online_count(list), MAX_PLAYERS]
	for p in list:
		_row(p, host)
	if list.is_empty():
		EUI.note(list_box, "No players yet.")
	host_box.visible = host
	if host:
		code_label.text = String(session.code) if String(session.code) != "" else "(none)"
	_claims(list if host else [])

## The working claim codes: "Claim code for Sam  ABCD-EFGH  [Copy] [Cancel]" plus how to use it.
func _claims(list: Array) -> void:
	EUI.clear(claim_box)
	var any := false
	for p in list:
		var c := String(p.get("claim", ""))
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
		var n := EUI.note(claim_box, "Send it to them privately. On the new PC they type it in Join > \"Moving to a new PC?\". "
			+ "It works once, for 24 hours; their old PC can't play that colony after.")
		n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		n.custom_minimum_size.x = GameTheme.px(PANEL_ART.x - 20)
	claim_box.visible = any

func _row(p: Dictionary, host: bool) -> void:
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
	GameTheme.set_min(nm, Vector2(ROW_NAME_ART, 0))
	var civ := EUI.note(h, String(p.get("civ", "")))
	civ.name = "Civ"
	civ.clip_text = true
	civ.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if bool(p.get("host", false)):
		var hm := EUI.heading(h, "Host")
		hm.name = "HostMark"
	if on:
		PingBars.cell(h, p, false)          # bars + "123 ms" (the host's row has its Host mark, so nothing here)
	var st := EUI.label(h, "Banned" if banned else ("Online" if on else "Offline"))
	st.name = "Status"
	st.add_theme_color_override(&"font_color", EUI.BAD if banned else (EUI.GOOD if on else EUI.MUTED))
	var gtext := goal_line(_sim(), pid)   # lane goal-cards: the player's goal under the row (in a game only)
	if gtext != "":
		EUI.note(list_box, gtext).name = "Goal_%d" % pid
	if not host or bool(p.get("host", false)) or bool(p.get("me", false)) or banned:
		return
	if on:
		var k := EUI.button(h, "Kick")
		k.name = "Kick"
		k.tooltip_text = "Remove %s now. Their colony stays and they can rejoin." % name_of(p)
		k.pressed.connect(kick_player.bind(pid))
		buttons["kick_%d" % pid] = k
	if session.has_method("new_claim"):
		var mv := EUI.button(h, "Move to new PC")
		mv.name = "Move"
		mv.tooltip_text = "%s is on a new PC or lost their save? Make a one-time claim code that moves their colony there." % name_of(p)
		mv.pressed.connect(move_player.bind(pid))
		buttons["move_%d" % pid] = mv
	var b := EUI.button(h, "Ban for good?" if _ban_ask == pid else "Ban")
	b.name = "Ban"
	b.tooltip_text = "Remove %s and never let them back in. Their colony stays." % name_of(p)
	b.pressed.connect(_ban_pressed.bind(pid))
	buttons["ban_%d" % pid] = b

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
	if not is_host():
		return _say("Only the host can remove players.")
	var who := _name_of_pid(pid)
	removed_pids[pid] = true
	removing.emit(pid)
	var err := String(session.kick(pid))
	if err != "":
		removed_pids.erase(pid)
		kept.emit(pid)
		return _say(friendly(err, who))
	_say("%s was removed. Their colony stays; they can rejoin." % who)
	return ""

func _ban_pressed(pid: int) -> void:
	if _ban_ask != pid:
		_ban_ask = pid
		var b: Button = buttons.get("ban_%d" % pid)
		if b != null:
			b.text = "Ban for good?"
		return
	ban_player(pid)

func ban_player(pid: int) -> String:
	_ban_ask = -1
	if not is_host():
		return _say("Only the host can ban players.")
	var who := _name_of_pid(pid)
	removed_pids[pid] = true
	removing.emit(pid)
	var err := String(session.ban(pid))
	if err != "":
		removed_pids.erase(pid)
		kept.emit(pid)
		return _say(friendly(err, who))
	_say("%s is banned from this world. Their colony stays." % who)
	if _open:
		rebuild()                          # the session emits roster_changed too; this covers a quiet fake
	return ""

## Move to new PC: a new one-time claim code for this colony (the old one stops), shown under the invite code.
func move_player(pid: int) -> String:
	if not is_host() or not session.has_method("new_claim"):
		return _say("Only the host can move a colony.")
	var who := _name_of_pid(pid)
	var err := String(session.new_claim(pid))
	if err != "":
		return _say(friendly(err, who))
	if _open:
		rebuild()                          # the session emits roster_changed too; this covers a quiet fake
	return _say("Claim code for %s: %s. Send it to them privately." % [who, claim_of(pid)])

func claim_of(pid: int) -> String:
	if not is_host() or not session.has_method("claim_info"):
		return ""
	return String(session.claim_info(pid).get("code", ""))

func copy_claim(pid: int) -> void:
	var c := claim_of(pid)
	if c == "":
		return
	DisplayServer.clipboard_set(c)
	_say("Claim code copied. Send it only to %s." % _name_of_pid(pid))

func cancel_claim(pid: int) -> String:
	if not is_host() or not session.has_method("cancel_claim"):
		return _say("Only the host can move a colony.")
	var err := String(session.cancel_claim(pid))
	if err != "":
		return _say(err)
	if _open:
		rebuild()
	return _say("Claim code for %s cancelled." % _name_of_pid(pid))

func new_code() -> String:
	if not is_host():
		return _say("Only the host can make a new invite code.")
	var c := String(session.rotate_code())
	code_label.text = c
	_say("New invite code %s. The old code no longer lets new players in." % c)
	return c

func copy_code() -> void:
	if not is_host() or String(session.code) == "":
		return
	DisplayServer.clipboard_set(String(session.code))
	_say("Invite code copied. Send it to your friends.")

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
	return t
