extends CanvasLayer
## WORLD requests (lane sm2-net): a small card at the top of the screen when a player asks to change everyone's world
## (pause, speed, difficulty, a cheat, an army) and this end is the one who answers: the host when it plays, or the
## admin (colony 0) of a server. One row per request in plain words ("Sam asks to pause the world") with Allow / Deny.
## The session keeps the requests (one per player per type, ASK_SECONDS); this only polls main.net a few times a
## second and calls grant / deny. Nothing here touches the sim.

const GameTheme = preload("res://ui/game_theme.gd")
const Defs = preload("res://sim/defs.gd")
const POLL := 0.25          # seconds between looks at the session
const NOTE_MS := 5000       # how long the server's "could not" line stays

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
	if note.visible and Time.get_ticks_msec() >= _note_until:
		note.visible = false
		ids += "!"   # (the card shrinks or hides)
	if ids == _shown:
		return
	_shown = ids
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
	l.text = "%s asks to %s" % [_name(net, int(a.pid)), words(a.cmd)]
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
		if int(r.get("pid", -2)) == pid and String(r.get("name", "")) != "":
			return String(r.name)
	return "Colony %d" % pid

## A WORLD command in plain words, after "<name> asks to".
static func words(cmd: Dictionary) -> String:
	var kind := String(cmd.get("type", ""))
	match kind:
		"pause":
			return "pause the world" if bool(cmd.get("on", false)) else "resume the world"
		"speed":
			return "set the world speed to %dx" % int(cmd.get("value", 1))
		"difficulty":
			var d := int(cmd.get("value", -1))
			return "set the difficulty to %s" % (Defs.DIFFICULTY_NAMES[d] if d >= 0 and d < Defs.DIFFICULTY_NAMES.size() else str(d))
		"cheat":
			var line := String(cmd.get("name", ""))
			var args = cmd.get("args", [])
			if args is Array:
				for x in args:
					line += " " + (str(int(x)) if (x is float and x == floorf(x)) else str(x))
			return "use the cheat \"%s\"" % line.strip_edges()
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
