extends CanvasLayer
## WORLD requests (lane sm2-net): a small card at the top of the screen when a player asks to change everyone's world
## (pause, speed, difficulty, a cheat, an army) and this end is the one who answers: the host when it plays, or the
## admin (colony 0) of a server. One row per request in plain words ("Sam asks to pause the world") with Allow / Deny.
## The session keeps the requests (one per player per type, ASK_SECONDS); this only polls main.net a few times a
## second and calls grant / deny. Nothing here touches the sim.

const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const POLL := 0.25          # seconds between looks at the session
const NOTE_MS := 5000       # how long the server's "could not" line stays
# A request is what another player's PC sent: any type, any length. The card shows it short, on its own lines, and never fails on it.
const MAX_TEXT := 80        # letters of a cheat's line, and of one word in it
const MAX_NAME := 24        # letters of a player's name
const MAX_ARGS := 4         # words after a cheat's name
const FOLD := 48            # letters on one line of the card

var main: Node
var root: Control
var panel: PanelContainer
var list: VBoxContainer
var note: Label
var _t := 0.0
var _shown := "-"           # the request ids on screen (rebuild only when they change)
var _net = null             # the session world_note is connected on
var _note_until := 0

static func attach(m: Node) -> CanvasLayer:
	var w: CanvasLayer = load("res://ui/world_requests.gd").new()
	w.main = m
	m.add_child(w)
	return w

func _init() -> void:
	layer = 8                     # with the full screens (added after them: drawn on top); console 9, pause menu 10 above
	name = "WorldRequests"
	root = Control.new()
	root.name = "WorldRequestsRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _place())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.visible = false
	root.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 4)
	panel.add_child(col)
	list = VBoxContainer.new()
	GameTheme.set_sep(list, 4)
	col.add_child(list)
	note = Label.new()
	note.visible = false
	col.add_child(note)
	_place()

func _process(delta: float) -> void:
	_t += delta
	if _t < POLL:
		return
	_t = 0.0
	refresh()

## The requests this end answers now ([] when it answers none): see Session.world_requests.
static func pending(net) -> Array:
	if net == null or not is_instance_valid(net) or not net.has_method("world_requests") or not bool(net.is_admin()):
		return []
	return net.world_requests()

## Look at the session again: rebuild the rows when the requests changed; show the card only when there is something.
func refresh() -> void:
	var net = main.net if main != null else null
	if net != _net:
		_net = net
		if net != null and is_instance_valid(net) and net.has_signal("world_note") and not net.world_note.is_connected(_on_note):
			net.world_note.connect(_on_note)
	var asks := pending(net)
	var ids := ""
	for a in asks:
		ids += String(a.id) + ","
	var over := note.visible and Time.get_ticks_msec() >= _note_until
	if over:
		ids += "!"   # (the card shrinks or hides)
	if ids == _shown or EUI.held(list):
		return
	_shown = ids
	if over:
		note.visible = false
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	for a in asks:
		list.add_child(_row(net, a))
	panel.visible = not asks.is_empty() or note.visible
	panel.reset_size()
	_place()

func _row(net, a: Dictionary) -> Control:
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 6)
	var l := Label.new()
	l.text = _fold("%s asks to %s%s" % [_name(net, int(a.pid)), words(a.cmd), _for_whom(net, int(a.pid), a.cmd)])
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var yes := Button.new()
	yes.text = "Allow"
	yes.pressed.connect(_answer.bind("grant", a))
	row.add_child(yes)
	var no := Button.new()
	no.text = "Deny"
	no.pressed.connect(_answer.bind("deny", a))
	row.add_child(no)
	return row

## Allow / Deny: the session answers (the host runs it; a server's admin sends it). The rows follow on the next look.
func _answer(op: String, a: Dictionary) -> void:
	var net = main.net if main != null else null
	if net == null or not is_instance_valid(net):
		return
	var why: String = net.grant(a.cmd, int(a.pid)) if op == "grant" else net.deny(a.cmd, int(a.pid))
	if why != "":
		_on_note(why)
	_shown = "-"
	_t = POLL

func _on_note(why: String) -> void:
	note.text = why
	note.visible = true
	_note_until = Time.get_ticks_msec() + NOTE_MS
	_shown = "-"
	_t = POLL

func _name(net, pid: int) -> String:
	for r in net.players_info():
		if int(r.get("pid", -2)) == pid:
			var nm := _text(r.get("name", ""), MAX_NAME)
			if nm != "" and nm != "?":
				return nm
	return "Colony %d" % pid

## " for Sam's colony" when the request changes another colony than the asker's own ("" otherwise). A cheat with no
## colony on it is for the first one (sim.gd "cheat").
func _for_whom(net, asker: int, cmd: Dictionary) -> String:
	var kind = cmd.get("type", "")
	if not (kind is String):
		return ""
	var to := asker
	if kind == "cheat":
		var p = cmd.get("pid", 0)
		if not _is_num(p):
			return " for colony ?"
		to = int(p)
	elif kind == "army_spawn":
		var f = cmd.get("faction", null)
		if not _is_num(f) or not AD.is_player(int(f)):
			return ""
		to = AD.faction_pid(int(f))
	return "" if to == asker else " for %s's colony" % _name(net, to)

static func _is_num(v) -> bool:
	return v is int or (v is float and is_finite(v))

## A sent value as short text on one line: a whole number without its ".0", anything that is not text or a number "?".
static func _text(v, most: int) -> String:
	if v is bool:
		return str(v)
	if _is_num(v):
		return str(int(v)) if v == floorf(v) else str(v)
	if not (v is String or v is StringName):
		return "?"
	var raw := String(v).substr(0, most * 4)
	var out := ""
	for i in raw.length():
		var c := raw.unicode_at(i)
		var bad := c < 32 or (c >= 127 and c < 160) or (c >= 0x2028 and c <= 0x202E)   # line breaks, tabs, text direction marks
		out += " " if bad else raw[i]
	return _cut(out.strip_edges(), most)

static func _cut(s: String, most: int) -> String:
	return s if s.length() <= most else s.substr(0, most - 3).strip_edges() + "..."

## The card's line over as many short lines as it needs, broken at a space where there is one.
static func _fold(s: String) -> String:
	var out := PackedStringArray()
	while s.length() > FOLD:
		var at := s.rfind(" ", FOLD)
		if at < FOLD / 2:
			at = FOLD
		out.append(s.substr(0, at))
		s = s.substr(at).strip_edges()
	out.append(s)
	return "\n".join(out)

## A WORLD command in plain words, after "<name> asks to". One line, never longer than a cheat's MAX_TEXT and its frame.
static func words(cmd: Dictionary) -> String:
	var kind := _text(cmd.get("type", ""), MAX_NAME)
	match kind:
		"pause":
			var on = cmd.get("on", false)
			if not (on is bool or _is_num(on)):
				return "pause or resume the world (?)"
			return "pause the world" if bool(on) else "resume the world"
		"speed":
			var v = cmd.get("value", 1)
			return "set the world speed to %s" % ("%dx" % int(v) if _is_num(v) else "?")
		"difficulty":
			var dv = cmd.get("value", -1)
			if not _is_num(dv):
				return "set the difficulty to ?"
			var d := int(dv)
			return "set the difficulty to %s" % (Defs.DIFFICULTY_NAMES[d] if d >= 0 and d < Defs.DIFFICULTY_NAMES.size() else str(d))
		"cheat":
			var line := _text(cmd.get("name", ""), MAX_TEXT)
			var args = cmd.get("args", [])
			if args is Array:
				for i in mini((args as Array).size(), MAX_ARGS):
					line += " " + _text(args[i], MAX_TEXT)
				if (args as Array).size() > MAX_ARGS:
					line += " ..."
			else:
				line += " " + _text(args, MAX_TEXT)   # (the sim takes a lone value as the one argument)
			return "use the cheat \"%s\"" % _cut(line.strip_edges(), MAX_TEXT)
		"army_spawn":
			return "spawn an army"
	return "change the world (%s)" % kind

## Top centre, under the HUD's top row.
func _place() -> void:
	panel.reset_size()
	var w := panel.get_combined_minimum_size().x
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.offset_left = -w / 2.0
	panel.offset_right = w / 2.0
	panel.offset_top = GameTheme.px(30)
	panel.offset_bottom = panel.offset_top + panel.get_combined_minimum_size().y
