extends CanvasLayer
## Colony UI: resource bar (top), build bar (bottom; B toggles it), building panel (right) and the
## placement tip that follows the mouse. Reads the sim to display; emits signals that main.gd
## turns into commands. Buttons never take keyboard focus (Space must stay "pause").

signal build_chosen(kind: String)
signal workers_delta(delta: int)
signal cancel_pressed
signal close_pressed

const Defs = preload("res://sim/defs.gd")

var res_label: Label
var build_bar: PanelContainer
var panel: PanelContainer
var tip: Label
var _title: Label
var _info: Label
var _workers_row: HBoxContainer
var _workers_label: Label
var _cancel: Button

func _ready() -> void:
	layer = 5
	var top := PanelContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top)
	res_label = _label(top, 15)
	top.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 4)
	top.grow_horizontal = Control.GROW_DIRECTION_BOTH

	build_bar = PanelContainer.new()
	add_child(build_bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	build_bar.add_child(row)
	_label(row, 13).text = "Build (B)"
	for kind in Defs.BUILD_ORDER:
		var b := _button(row, "%s\n%s" % [Defs.BUILDINGS[kind].name, cost_text(Defs.BUILDINGS[kind].cost)])
		b.custom_minimum_size = Vector2(92, 0)
		b.pressed.connect(func(): build_chosen.emit(kind))
		b.name = "Build_" + kind
	build_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 6)
	build_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	build_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN

	panel = PanelContainer.new()
	panel.visible = false
	panel.custom_minimum_size = Vector2(230, 0)
	add_child(panel)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	m.add_child(v)
	_title = _label(v, 16)
	_info = _label(v, 13)
	_workers_row = HBoxContainer.new()
	v.add_child(_workers_row)
	_label(_workers_row, 14).text = "Workers "
	_button(_workers_row, " - ").pressed.connect(func(): workers_delta.emit(-1))
	_workers_label = _label(_workers_row, 14)
	_button(_workers_row, " + ").pressed.connect(func(): workers_delta.emit(1))
	_cancel = _button(v, "Cancel construction (refund)")
	_cancel.pressed.connect(func(): cancel_pressed.emit())
	_button(v, "Close (Esc)").pressed.connect(func(): close_pressed.emit())
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH

	tip = _label(self, 13)
	tip.visible = false

func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 12)
	parent.add_child(b)
	return b

static func cost_text(cost: Array) -> String:
	var parts: Array = []
	for r in Defs.RES_COUNT:
		if cost[r] > 0:
			parts.append("%d %s" % [cost[r], Defs.RES_NAMES[r]])
	return "free" if parts.is_empty() else ", ".join(parts)

func toggle_build_bar() -> void:
	build_bar.visible = not build_bar.visible

## Resource bar + (if open) the selected building's panel.
func refresh(sim, selected_id: int) -> void:
	var c = sim.colony
	var s: Array = c.stock
	var t := "Logs %d    Stone %d    Food %d    Planks %d      Colonists %d (%d idle)      Storage %d/%d" % [
		s[0], s[1], s[2], s[3], c.population(), c.idle_count(), c.stock_total(), c.capacity()]
	if c.storage_free() <= 0:
		t += "  FULL!"
		res_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	else:
		res_label.remove_theme_color_override("font_color")
	if c.productivity() < 100:
		t += "      Hungry: work speed %d%%" % c.productivity()
	res_label.text = t
	if panel.visible:
		show_building(sim, selected_id)

func show_building(sim, id: int) -> void:
	var c = sim.colony
	var b = c.building(id)
	if b == null:
		panel.visible = false
		return
	panel.visible = true
	var d: Dictionary = Defs.BUILDINGS[b.kind]
	var lines: Array = []
	if not b.done:
		_title.text = d.name + " (construction site)"
		var parts: Array = []
		for r in Defs.RES_COUNT:
			if d.cost[r] > 0:
				parts.append("%d/%d %s" % [b.delivered[r], d.cost[r], Defs.RES_NAMES[r]])
		lines.append("Materials: " + (", ".join(parts) if not parts.is_empty() else "none needed"))
		lines.append("Built: %d%%" % int(100.0 * b.progress / (int(d.build) * 100)))
		lines.append("Idle colonists haul and build.")
	else:
		_title.text = d.name
		match b.kind:
			"crate", "storage":
				lines.append("Stores %d goods. Colony: %d/%d" % [int(d.store), c.stock_total(), c.capacity()])
			"shelter":
				lines.append("Sleeps %d colonists through cold nights and storms." % Defs.SHELTER_CAP)
				var n := 0
				for a in c.agents:
					n += int(a.sh == b.id)
				if sim.shelter_call():
					lines.append("Tonight: %d/%d" % [n, Defs.SHELTER_CAP])
			"campfire":
				lines.append("Keeps colonists within %d tiles warm at night." % Defs.WARM_RADIUS)
				lines.append("Night creatures won't enter its light (%d tiles)." % Defs.LIGHT_RADIUS)
			"woodcutter", "quarry", "forager":
				lines.append("Gathers within %d tiles." % int(d.radius))
			"farm":
				var grow := 0
				var ripe := 0
				for tk in b.field:
					var p := Defs.key_tile(tk)
					var tt: int = sim.world.tile(p.x, p.y)
					grow += int(tt == Defs.Terrain.CROP)
					ripe += int(tt == Defs.Terrain.RIPE)
				lines.append("Fields %d: %d growing, %d ripe" % [b.field.size(), grow, ripe])
			"sawmill":
				lines.append("Logs waiting: %d (+%d coming)" % [b.inp[Defs.Res.LOGS], b.inp_inc[Defs.Res.LOGS]])
				lines.append("1 log -> %d planks" % Defs.SAWMILL_PLANKS_PER_LOG)
		var held: Array = []
		for r in Defs.RES_COUNT:
			if b.out[r] > 0:
				held.append("%d %s" % [b.out[r], Defs.RES_NAMES[r]])
		if not held.is_empty():
			lines.append("Waiting for haulers: " + ", ".join(held))
	_info.text = "\n".join(lines)
	var cap := int(d.cap)
	_workers_row.visible = b.done and cap > 0
	_workers_label.text = " %d / %d " % [b.workers, cap]
	_cancel.visible = not b.done

func set_tip(text: String, at: Vector2, ok: bool) -> void:
	tip.visible = text != ""
	tip.text = text
	tip.position = at + Vector2(18, 14)
	tip.add_theme_color_override("font_color", Color(0.75, 1.0, 0.75) if ok else Color(1.0, 0.6, 0.55))
