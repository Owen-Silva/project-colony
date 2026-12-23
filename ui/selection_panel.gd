extends CanvasLayer
## Selection panel (lane orders, 2026-12-05): bottom-left parchment card while colonists are selected.
## "N selected", what they are doing (a count per activity; colonists stay unnamed), the order hints and Stop.
## Owned by game/selection_layer.gd, which calls refresh() every frame (the text is rebuilt at most 5x a second).
## The hint lines follow the mode: command mode (lane command-areas) says what right-click does there.

signal stop_pressed

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")   # MP-UI: MY colony and hero (pid 0 in single player)
const Notables = preload("res://ui/people_notables.gd")   # lane notable: names of known people
const T = Defs.Terrain
## Activities in display order (activity() returns one of these).
const ORDER := ["Chopping", "Mining", "Picking berries", "Harvesting", "Carrying", "Hauling", "Building",
	"Walking", "Waiting", "Area cleared", "Idle (done)", "At their job", "Farming", "Working", "Wandering", "Idle", "Sheltering", "Hurt"]
const REFRESH_S := 0.2
const HINT := "Right-click: order\nRight-drag: work area\nEsc: stop + deselect"
const HINT_COMMAND := "Right-click: order\nRight-drag: area for them\nRight-click an area: menu"

var root: Control
var card: PanelContainer
var title: Label
var lines: Label
var hint: Label
var stop_button: Button
var _next := 0.0
var _last_text := ""
var _command := false            # the hint shows command mode's lines

func _ready() -> void:
	layer = 5
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	add_child(root)
	card = PanelContainer.new()
	card.theme_type_variation = &"GamePanel"
	card.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks on the card never reach the world
	root.add_child(card)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 2)
	card.add_child(col)
	title = _label(col)
	title.theme_type_variation = &"PanelTitle"
	lines = _label(col)
	hint = _label(col)
	hint.text = HINT
	hint.modulate = Color(1, 1, 1, 0.75)
	stop_button = Button.new()
	stop_button.text = "Stop"
	stop_button.focus_mode = Control.FOCUS_NONE
	stop_button.theme_type_variation = &"GameButton"
	GameTheme.set_font(stop_button, 1)
	stop_button.pressed.connect(func(): stop_pressed.emit())
	col.add_child(stop_button)
	card.visible = false
	_layout()

func _label(parent: Node) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _layout() -> void:
	if card == null:
		return
	var k := GameTheme.ui_scale
	card.reset_size()
	card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 6 * k)

## ids = the selected colonists (sorted); show = the HUD is up (not the map, title or F1); command = command mode
## is on (its hint lines).
func refresh(sim, ids: Array, show: bool, now: float, command := false) -> void:
	if card == null:
		return
	var on: bool = show and not ids.is_empty() and Contract.has_colony(sim)
	if card.visible != on:
		card.visible = on
		_next = 0.0
	if command != _command:
		_command = command
		hint.text = HINT_COMMAND if command else HINT
		_layout()
	if not on or now < _next:
		return
	_next = now + REFRESH_S
	var counts := {}
	var ordered := 0
	var ords = Contract.orders(sim)
	for a in Contract.colony(sim).agents:
		if not ids.has(int(a.id)):
			continue
		var act := activity(sim, a)
		counts[act] = int(counts.get(act, 0)) + 1
		if ords.has(int(a.id)):
			ordered += 1
	var text := ""
	for act in ORDER:
		if counts.has(act):
			text += ("\n" if text != "" else "") + line(act, counts[act])
	var head := "%d selected" % ids.size()
	if ids.size() == 1:                                  # lane notable: one known person picked reads by name
		var known := Notables.name_only(sim, int(ids[0]))
		if known != "":
			head = known
	stop_button.disabled = ordered == 0
	if head + text != _last_text:
		_last_text = head + text
		title.text = head
		lines.text = text
		card.reset_size()
		_layout()

## One panel line: "3 chopping"; a finished work area reads "Area cleared: 3 idle" (orders2).
static func line(act: String, n: int) -> String:
	if act == "Area cleared":
		return "Area cleared: %d idle" % n
	return "%d %s" % [n, act.to_lower()]

## What one colonist is doing, in words (one of ORDER).
static func activity(sim, a: Dictionary) -> String:
	if a.down:
		return "Hurt"
	var o: Dictionary = Contract.orders(sim).get_order(int(a.id))
	var t: Dictionary = a.task
	match String(t.get("k", "")):
		"gather":
			if t.get("s", "") != "go" or a.carry >= 0:
				return "Carrying"
			var p := Defs.key_tile(int(t.t))
			match int(sim.world.tile(p.x, p.y)):
				T.FOREST:
					return "Chopping"
				T.ROCK, T.BOULDER:
					return "Mining"
				T.BUSH:
					return "Picking berries"
			return "Carrying"
		"farm":
			return "Harvesting" if not o.is_empty() else "Farming"
		"haul":
			return "Hauling"
		"build":
			return "Building"
		"wander":
			return "Walking" if not o.is_empty() else "Wandering"
		"shelter":
			return "Sheltering"
		"":
			if not o.is_empty():
				if String(o.k) == "hold":
					return "Area cleared" if String(o.get("done", "")) == "area" else "Idle (done)"
				return "Waiting"
			return "At their job" if int(a.b) != 0 else "Idle"
	return "Working"
