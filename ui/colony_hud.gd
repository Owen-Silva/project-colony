extends CanvasLayer
## Colony HUD: resource bar (top), the 9-slot hotbar (bottom centre) with the selected item's name,
## the compact pack display, the building panel (right-click a building: workers - / +) and the
## placement tip. Look = our own theme (ui/game_theme.gd type variations), not Minecraft's.
## Buttons are FOCUS_NONE so game keys stay with main.gd. Signals -> main -> commands.

signal workers_delta(delta: int)
signal cancel_pressed
signal close_pressed
signal slot_clicked(index: int)

const Defs = preload("res://sim/defs.gd")
const TileArt = preload("res://game/tile_art.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")

const SLOT_PX := 52
const NAME_SHOW_S := 2.0             # the selected slot's name fades after this long

var root: Control                    # every HUD control lives under this (one theme owner)
var res_label: Label
var _res_counts: Array = []          # one Label per resource
var _res_icons: Array = []
var _res_bar: PanelContainer
const BASIC_RES := 4                 # logs, stone, food, planks always show; the rest once you have some
var hotbar_box: PanelContainer
var slots: Array = []                # PanelContainer per slot
var _slot_icons: Array = []
var item_name: Label
var pack_box: PanelContainer
var pack_label: Label
var _pack_bar: ProgressBar
var panel: PanelContainer
var tip: Label
var _tip_box: PanelContainer
var _title: Label
var _info: Label
var _workers_row: HBoxContainer
var _workers_label: Label
var _cancel: Button
var _hint: Label
var _items: Array = []
var _selected := 0
var _name_t := 0.0

static var _icons := {}

static func icon(kind: String) -> Texture2D:
	if kind == "" or not Defs.BUILDINGS.has(kind):
		return null
	if not _icons.has(kind):
		var s: Vector2i = Defs.BUILDINGS[kind].size
		_icons[kind] = TileArt.build_building(kind, s.x, s.y)
	return _icons[kind]

func _ready() -> void:
	layer = 5
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root)
	add_child(root)
	_build_resource_bar()
	_build_hotbar()
	_build_panel()
	_tip_box = PanelContainer.new()
	_tip_box.theme_type_variation = &"GameTooltip"
	_tip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip_box.visible = false
	root.add_child(_tip_box)
	tip = _label(_tip_box, 13)

func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	b.add_theme_font_size_override("font_size", 14)
	parent.add_child(b)
	return b

func _build_resource_bar() -> void:
	var bar := PanelContainer.new()
	_res_bar = bar
	bar.theme_type_variation = &"ResourceBar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(row)
	var goods: Array = TileArt.build_goods()
	for r in Defs.RES_COUNT:
		var ic := TextureRect.new()
		ic.texture = goods[r]
		ic.custom_minimum_size = Vector2(24, 24)
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.tooltip_text = Defs.RES_NAMES[r].capitalize()
		row.add_child(ic)
		_res_icons.append(ic)
		var l := _label(row, 16)
		l.custom_minimum_size = Vector2(34, 0)
		_res_counts.append(l)
	res_label = _label(row, 14)
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 6)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH

func _build_hotbar() -> void:
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.alignment = BoxContainer.ALIGNMENT_END
	col.add_theme_constant_override("separation", 4)
	root.add_child(col)
	item_name = _label(col, 16)
	item_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hotbar_box = PanelContainer.new()
	hotbar_box.theme_type_variation = &"SlotBar"
	hotbar_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(hotbar_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	hotbar_box.add_child(row)
	for i in 9:
		var s := PanelContainer.new()
		s.theme_type_variation = &"Slot"
		s.custom_minimum_size = Vector2(SLOT_PX, SLOT_PX)
		s.mouse_filter = Control.MOUSE_FILTER_STOP
		s.gui_input.connect(_on_slot_input.bind(i))
		row.add_child(s)
		var ic := TextureRect.new()
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.add_child(ic)
		var n := _label(s, 12)
		n.text = str(i + 1)
		n.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		n.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		slots.append(s)
		_slot_icons.append(ic)
	col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 8)
	col.grow_horizontal = Control.GROW_DIRECTION_BOTH
	col.grow_vertical = Control.GROW_DIRECTION_BEGIN

	# Compact pack display: just right of the hotbar's top edge (health sits on the left, survival HUD).
	pack_box = PanelContainer.new()
	pack_box.theme_type_variation = &"ResourceBar"
	pack_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(pack_box)
	var pr := HBoxContainer.new()
	pr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pack_box.add_child(pr)
	pack_label = _label(pr, 14)
	_pack_bar = ProgressBar.new()
	_pack_bar.theme_type_variation = &"HealthBar"
	_pack_bar.show_percentage = false
	_pack_bar.custom_minimum_size = Vector2(90, 14)
	_pack_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pack_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pack_bar.add_theme_stylebox_override("fill", GameTheme._box(Color(0.93, 0.66, 0.29), GameTheme.INK, 3, 6, 0.0))
	pr.add_child(_pack_bar)
	pack_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	pack_box.offset_left = 12
	pack_box.offset_right = 12 + 250
	pack_box.offset_bottom = -(8 + SLOT_PX + 40)
	pack_box.offset_top = pack_box.offset_bottom - 34
	pack_box.visible = false

func _on_slot_input(e: InputEvent, i: int) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		slot_clicked.emit(i)
		root.accept_event()

## Show the hotbar contents (9 building ids, "" = empty hand) and the selected slot.
func set_hotbar(items: Array, selected: int) -> void:
	var changed := selected != _selected or items != _items
	_items = items.duplicate()
	_selected = selected
	for i in slots.size():
		var id: String = String(items[i]) if i < items.size() else ""
		slots[i].theme_type_variation = &"SlotSelected" if i == selected else &"Slot"
		_slot_icons[i].texture = icon(id)
		var e := Contract.entry(id)
		slots[i].tooltip_text = "" if e.is_empty() else "%s\n%s\n%s" % [e.name, cost_text(e.cost), e.get("desc", "")]
	if changed:
		var cur: String = String(items[selected]) if selected < items.size() else ""
		var e := Contract.entry(cur)
		item_name.text = "Hand" if e.is_empty() else "%s   (%s)" % [e.name, cost_text(e.cost)]
		_name_t = NAME_SHOW_S

func _process(delta: float) -> void:
	if _name_t > 0.0:
		_name_t -= delta
	item_name.modulate.a = clampf(_name_t / 0.5, 0.0, 1.0)

static func cost_text(cost) -> String:
	return Contract.cost_text(cost)

## Resource bar, pack display and (if open) the selected building's panel.
func refresh(sim, selected_id: int) -> void:
	var c = sim.colony
	var s: Array = c.stock
	var relayout := false
	for r in Defs.RES_COUNT:
		_res_counts[r].text = str(s[r])
		var show: bool = r < BASIC_RES or int(s[r]) > 0
		relayout = relayout or show != _res_counts[r].visible
		_res_counts[r].visible = show
		_res_icons[r].visible = show
	var t := "   Colonists %d (%d idle)   Storage %d/%d" % [c.population(), c.idle_count(), c.stock_total(), c.capacity()]
	if c.storage_free() <= 0:
		t += "  FULL!"
		res_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	else:
		res_label.remove_theme_color_override("font_color")
	if c.productivity() < 100:
		t += "   Hungry: work %d%%" % c.productivity()
	if res_label.text != t:
		relayout = true
	res_label.text = t
	if relayout:                     # shrink/grow the bar to its content, kept centred
		_res_bar.reset_size()
		_res_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 6)
	pack_box.visible = Contract.has_pack(sim)
	if pack_box.visible:
		var tot := Contract.pack_total(sim)
		var lim := maxi(1, Contract.pack_limit(sim))
		pack_label.text = "Pack %d/%d " % [tot, lim]
		_pack_bar.max_value = lim
		_pack_bar.value = tot
		pack_label.add_theme_color_override("font_color", Color(1.0, 0.6, 0.5) if tot >= lim else GameTheme.PAPER)
	if panel.visible:
		show_building(sim, selected_id)

func _build_panel() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	panel.custom_minimum_size = Vector2(250, 0)
	root.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	panel.add_child(v)
	_title = _label(v, 18)
	_title.add_theme_color_override("font_color", Color(1.0, 0.82, 0.45))
	_info = _label(v, 13)
	_workers_row = HBoxContainer.new()
	v.add_child(_workers_row)
	_label(_workers_row, 15).text = "Workers "
	_button(_workers_row, " - ").pressed.connect(func(): workers_delta.emit(-1))
	_workers_label = _label(_workers_row, 15)
	_button(_workers_row, " + ").pressed.connect(func(): workers_delta.emit(1))
	_cancel = _button(v, "Cancel construction (refund)")
	_cancel.pressed.connect(func(): cancel_pressed.emit())
	_hint = _label(v, 12)
	_hint.modulate = Color(1, 1, 1, 0.75)
	_button(v, "Close (Esc)").pressed.connect(func(): close_pressed.emit())
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 10)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH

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
	_hint.visible = bool(d.get("buildable", true))
	_hint.text = "Hold left click on it to take it down (refund)." if b.done else "Or hold left click on it to cancel."

func set_tip(text: String, at: Vector2, ok: bool) -> void:
	_tip_box.visible = text != ""
	tip.text = text
	_tip_box.reset_size()
	_tip_box.position = at + Vector2(18, 14)
	tip.add_theme_color_override("font_color", Color(0.75, 1.0, 0.75) if ok else Color(1.0, 0.6, 0.55))
