extends VBoxContainer
## SPACE: the rocket's part of the building panel, for a finished launch pad of mine: how far the rocket is, what it still
## takes, why it waits, and Build a rocket / Stop building. ui/colony_hud.gd hooks it in like the port row and calls
## show_building(sim, id) four times a second while the panel is open; a text is written only when it changes.

signal command(cmd: Dictionary)
signal flight_pressed(what: String, pad: int)   # "load" | "where" | "launch" | "up": game/space_ui.gd answers

const GT = preload("res://ui/game_theme.gd")
const C = preload("res://ui/contract.gd")
const Commands = preload("res://sim/commands.gd")
const Pad = preload("res://sim/space/pad.gd")
const WHY_RED := Color(0.62, 0.12, 0.08)      # levels_panel.gd's dark red
const WRAP := 150                              # like the level section: the panel never widens for a long line
const KINDS := [["Transport", "Build a rocket", "Carries people, goods, soldiers and vehicles to other planets."],
	["Fighter", "Build a fighter", "Fights ships in orbit and can shoot at the ground. Carries only its pilot."],
	["Platform", "Build a platform", "The strongest guns. It goes up over this planet and stays there for good."]]   # by Ships.Kind
const STOP_TIP := "Goods already built in are lost. Unused goods go back to storage."

var info: Label
var bar: ProgressBar
var needs: Label
var why: Label
var build_btn: Button
var kind := 0                    # what Build builds (Ships.Kind)
var kind_row: HFlowContainer     # one button a kind, and a line on what the chosen one is for: only on an empty pad
var kind_for: Label
var stop_btn: Button
var sure: Label
var yes_btn: Button
var no_btn: Button
var flight: HFlowContainer       # Load, Where to, Launch, Go up: only for a rocket that is ready
var flight_info: Label           # who and what is aboard, and where it goes
var flight_why: Label            # why Launch can't be pressed
var load_btn: Button
var where_btn: Button
var launch_btn: Button
var up_btn: Button               # into orbit over this planet: the only one a platform has
var flight_view := Callable()    # (sim, pad id) -> {"info", "why", "load", "fly", "up", "up_why", "up_tip"}: set by game/space_ui.gd, asked while a rocket is ready
var building_id := -1
var asking := false              # Stop building was pressed once
var _sim = null

static func hook(hud: Node, parent: Node):
	var r = load("res://ui/pad_panel.gd").new()
	parent.add_child(r)
	r.command.connect(func(cmd: Dictionary): hud.command.emit(cmd))
	return r

func _init() -> void:
	name = "PadRow"
	GT.set_sep(self, 2)
	info = _label("PadInfo")
	bar = ProgressBar.new()
	bar.name = "PadBar"
	bar.show_percentage = false
	GT.set_min(bar, Vector2(WRAP, 6))
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bar)
	needs = _label("PadNeeds")
	why = _label("PadWhy")
	why.add_theme_color_override("font_color", WHY_RED)
	sure = _label("PadSure")
	sure.text = STOP_TIP
	var h := HBoxContainer.new()
	h.name = "PadButtons"
	GT.set_sep(h, 3)
	add_child(h)
	build_btn = _button(h, "Build a rocket", "BuildRocket")
	build_btn.pressed.connect(func(): _send(true))
	stop_btn = _button(h, "Stop building", "StopRocket")
	stop_btn.tooltip_text = STOP_TIP
	stop_btn.pressed.connect(_ask.bind(true))
	yes_btn = _button(h, "Stop it", "StopYes")
	yes_btn.pressed.connect(func(): _send(false))
	no_btn = _button(h, "Keep building", "StopNo")
	no_btn.pressed.connect(_ask.bind(false))
	kind_for = _label("KindFor")
	kind_row = HFlowContainer.new()
	kind_row.name = "KindButtons"
	add_child(kind_row)
	var one := ButtonGroup.new()
	for i in KINDS.size():
		var k := _button(kind_row, KINDS[i][0], "Kind" + KINDS[i][0])
		k.toggle_mode = true
		k.button_group = one
		k.pressed.connect(_pick.bind(i))
	move_child(kind_row, h.get_index())      # above Build: first what, then the button
	move_child(kind_for, h.get_index())
	flight = HFlowContainer.new()
	flight.name = "FlightButtons"
	GT.set_sep(flight, 3)
	flight.visible = false
	flight_info = _label("FlightInfo")
	add_child(flight)
	load_btn = _flight("Load", "FlightLoad", "load")
	where_btn = _flight("Where to", "FlightWhere", "where")
	launch_btn = _flight("Launch", "FlightLaunch", "launch")
	up_btn = _flight("Go up", "FlightUp", "up")
	flight_why = _label("FlightWhy")
	visible = false

func _flight(text: String, nm: String, what: String) -> Button:
	var b := _button(flight, text, nm)
	b.pressed.connect(func(): flight_pressed.emit(what, building_id))
	return b

func _label(nm: String) -> Label:
	var l := Label.new()
	l.name = nm
	GT.set_font(l, 1)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(l, Vector2(WRAP, 0))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l

func _button(parent: Node, text: String, nm: String) -> Button:
	var b := Button.new()
	b.name = nm
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, 1)
	parent.add_child(b)
	return b

func _send(on: bool) -> void:
	if _sim != null and building_id >= 0:
		command.emit(Commands.space_rocket(_sim.tick, building_id, on, 0, kind if on else 0))
	_ask(false)

func _pick(k: int) -> void:
	kind = k
	if _sim != null:
		show_building(_sim, building_id)

func _show_kinds(on: bool) -> void:
	_show(kind_row, on)
	_text(kind_for, KINDS[kind][2] if on else "")
	if on:
		build_btn.text = KINDS[kind][1]      # Button writes only a new text
		(kind_row.get_child(kind) as Button).set_pressed_no_signal(true)

func _ask(on: bool) -> void:
	asking = on
	if _sim != null:
		show_building(_sim, building_id)

func show_building(sim, id: int) -> void:
	_sim = sim
	if id != building_id:
		asking = false
		kind = 0
	building_id = id
	var c = C.colony(sim) if sim != null else null
	var b = c.building(id) if c != null else null
	if b == null or b.kind != Pad.KIND or not b.done:
		_show(self, false)
		return
	var st := Pad.state(b)
	asking = asking and st == Pad.BUILDING
	_text(info, info_line(b))
	_text(needs, needs_line(b, kind))
	_text(why, Pad.why_in(c, b))
	_show(bar, st == Pad.BUILDING or st == Pad.FILLING)
	var pct := Pad.fuel_pct(b) if st == Pad.FILLING else Pad.built_pct(b)
	if int(bar.value) != pct:
		bar.value = pct
	_show(sure, asking)
	_show(build_btn, st == Pad.EMPTY)
	_show_kinds(st == Pad.EMPTY)
	var shut := Pad.order_error(c, b) != ""
	if build_btn.disabled != shut:
		build_btn.disabled = shut
	_show(stop_btn, st == Pad.BUILDING and not asking)
	_show(yes_btn, asking)
	_show(no_btn, asking)
	_show_flight(sim, id, st == Pad.READY and flight_view.is_valid())
	_show(self, true)

## A ship of mine that stands in the open (ui/ship_card.gd): only the flight part. `pad` = minus its ship id.
func show_ship(sim, pad: int) -> void:
	_sim = sim
	building_id = pad
	asking = false
	for n in [info, bar, needs, why, sure, build_btn, stop_btn, yes_btn, no_btn]:
		_show(n, false)
	_show_kinds(false)
	_show_flight(sim, pad, flight_view.is_valid())
	_show(self, true)

func _show_flight(sim, id: int, on: bool) -> void:
	var f: Dictionary = flight_view.call(sim, id) if on else {}
	_text(flight_info, String(f.get("info", "")))
	_text(flight_why, String(f.get("why", "")))
	_show(flight, on)
	_show(load_btn, bool(f.get("load", true)))             # a platform takes nothing aboard and lands nowhere
	_show(where_btn, bool(f.get("fly", true)))
	_show(launch_btn, bool(f.get("fly", true)))
	if on and launch_btn.disabled != (f.why != ""):
		launch_btn.disabled = f.why != ""
	if on and launch_btn.tooltip_text != f.why:
		launch_btn.tooltip_text = f.why
	_show(up_btn, bool(f.get("up", false)))
	var no := String(f.get("up_why", ""))
	var tip := no if no != "" else String(f.get("up_tip", ""))
	if up_btn.disabled != (no != ""):
		up_btn.disabled = no != ""
	if up_btn.tooltip_text != tip:
		up_btn.tooltip_text = tip

static func info_line(b: Dictionary) -> String:
	match Pad.state(b):
		Pad.EMPTY:
			return "No rocket on the pad."
		Pad.BUILDING:
			return "%s: %d%% built. Now: %s." % [Pad.NAMES[Pad.kind_of(b)], Pad.built_pct(b),
				String(Pad.steps_of(b)[int(b.rk.s)].name).to_lower()]
		Pad.FILLING:
			return "%s built. Fuel: %d%%." % [Pad.NAMES[Pad.kind_of(b)], Pad.fuel_pct(b)]
	return "Ready to load." if Pad.kind_of(b) != 2 else "Ready to go up."

## Everything a new ship of `new_kind` takes, or what this one still takes ("" = nothing).
static func needs_line(b: Dictionary, new_kind := 0) -> String:
	var parts: Array = []
	for e in Pad.to_go(b, new_kind):
		parts.append(C.amount(int(e[1]), int(e[0])))
	if parts.is_empty():
		return ""
	if Pad.state(b) == Pad.EMPTY:
		return "A %s takes %s." % [Pad.NAMES[new_kind].to_lower(), ", ".join(parts)]
	return "Still needed: %s." % ", ".join(parts)

func _text(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t
	_show(l, t != "")

static func _show(n: Control, on: bool) -> void:
	if n.visible != on:
		n.visible = on
