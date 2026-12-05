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
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")   # shared ArtSet icons (+ placeholder chips)

const NAME_SHOW_S := 2.0             # the selected slot's name fades after this long
const BASIC_RES := 4                 # logs, stone, food, planks always show; the rest once the colony has had some
const WARN := Color(0.66, 0.12, 0.08) # dark red on the light ResourceBar / parchment
const RES_COLUMNS := 6               # resource chips per row: all 11 = 2 rows, ~240 art px wide

var root: Control                    # every HUD control lives under this (one theme owner)
var res_label: Label                 # second row of the resource bar: colonists, storage, FULL / hungry
var _res_counts: Array = []          # one Label per resource (Res order)
var _res_icons: Array = []           # one TextureRect per resource
var _res_chips: Array = []           # icon + count box per resource
var _res_seen: Array = []            # the colony has held some of it (stays shown after)
var _res_bar: PanelContainer
var hotbar_box: PanelContainer
var slots: Array = []                # PanelContainer per slot
var _slot_icons: Array = []
var _slot_keys: Array = []          # the 1-9 key-hint labels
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
var _hotbar_col: VBoxContainer

## A building kind's 16x16 UI icon (ArtSet; placeholder until the art lands).
static func icon(kind: String) -> Texture2D:
	if kind == "" or not Defs.BUILDINGS.has(kind):
		return null
	return Inventory.icon(kind)

func _ready() -> void:
	layer = 5
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)      # first: sets GameTheme.ui_scale for the build below
	scaler.rescaled.connect(func(_s): _layout())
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
	_layout()

## Places everything that sits at code offsets (in art px, so 720p and 1080p look the same).
func _layout() -> void:
	var k := GameTheme.ui_scale
	_res_bar.reset_size()
	_res_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 3 * k)
	_hotbar_col.reset_size()
	_hotbar_col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 4 * k)
	pack_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	pack_box.offset_left = 6 * k
	pack_box.offset_right = (6 + 125) * k
	pack_box.offset_bottom = -(4 + 24 + 10 + 20) * k
	pack_box.offset_top = pack_box.offset_bottom - 17 * k
	panel.reset_size()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 5 * k)

func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1 if size < 22 else 2)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	parent.add_child(b)
	return b

## Top strip: one chip (16x16 icon + count) per resource in a grid of RES_COLUMNS, colony status
## below. Never-had stage 2 goods stay hidden until the colony first holds some (a young colony
## shows one row of 4); with all 11 it is 2 rows, ~240 art px wide (~480 px at 720p), so it clears
## the clock card on the left and the status text on the right at any ui scale.
func _build_resource_bar() -> void:
	var bar := PanelContainer.new()
	_res_bar = bar
	bar.theme_type_variation = &"ResourceBar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bar)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(col, 1)
	bar.add_child(col)
	var row := GridContainer.new()               # two rows of up to RES_COLUMNS chips
	row.columns = RES_COLUMNS
	row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	GameTheme.set_sep(row, 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(row)
	for r in Defs.RES_COUNT:
		var chip := HBoxContainer.new()
		GameTheme.set_sep(chip, 1)
		chip.tooltip_text = String(Defs.RES_NAMES[r]).capitalize()
		chip.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(chip)
		var ic := TextureRect.new()
		ic.texture = Inventory.good_icon(r)
		GameTheme.set_min(ic, Vector2(16, 16))
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.mouse_filter = Control.MOUSE_FILTER_PASS
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chip.add_child(ic)
		var l := _label(chip, 16)
		l.text = "0"
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_res_chips.append(chip)
		_res_icons.append(ic)
		_res_counts.append(l)
		_res_seen.append(r < BASIC_RES)
		chip.visible = r < BASIC_RES
	res_label = _label(col, 14)
	res_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func _build_hotbar() -> void:
	var col := VBoxContainer.new()
	_hotbar_col = col
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.alignment = BoxContainer.ALIGNMENT_END
	GameTheme.set_sep(col, 2)
	root.add_child(col)
	item_name = _label(col, 16)
	item_name.theme_type_variation = &"HudLabel"
	item_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hotbar_box = PanelContainer.new()
	hotbar_box.theme_type_variation = &"SlotBar"
	hotbar_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(hotbar_box)
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 1)
	hotbar_box.add_child(row)
	for i in 9:
		var s := PanelContainer.new()
		s.theme_type_variation = &"Slot"
		s.mouse_filter = Control.MOUSE_FILTER_STOP
		s.gui_input.connect(_on_slot_input.bind(i))
		row.add_child(s)
		var ic := TextureRect.new()
		GameTheme.set_min(ic, Vector2(16, 16))
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.add_child(ic)
		# Key hint (1-9): light outlined digit in the slot's top-left corner, drawn over the icon, so it
		# reads the same on every slot (it used to be an ink digit under the icons: only the empty slot 9
		# showed it, as a stray "P"-like glyph).
		var n := _label(s, 12)
		n.theme_type_variation = &"HudLabel"
		n.text = str(i + 1)
		n.modulate = Color(1, 1, 1, 0.9)
		n.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		n.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_slot_keys.append(n)
		slots.append(s)
		_slot_icons.append(ic)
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
	_pack_bar = ProgressBar.new()                 # the theme's slim carved bar
	_pack_bar.show_percentage = false
	GameTheme.set_min(_pack_bar, Vector2(45, 7))
	_pack_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pack_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pack_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pr.add_child(_pack_bar)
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
	if _name_t <= 0.0 and not item_name.visible:
		return                       # faded out: nothing to do (and nothing drawn)
	_name_t -= delta
	var a := clampf(_name_t / 0.5, 0.0, 1.0)
	item_name.modulate.a = a
	item_name.visible = a > 0.0      # hidden, not drawn at alpha 0 (it sits in the hotbar column: keep its space)

static func cost_text(cost) -> String:
	return Contract.cost_text(cost)

## Resource bar, pack display and (if open) the selected building's panel.
func refresh(sim, selected_id: int) -> void:
	var c = sim.colony
	var s: Array = c.stock
	var relayout := false
	for r in Defs.RES_COUNT:
		var n := int(s[r])
		var txt := str(n)
		relayout = relayout or _res_counts[r].text.length() != txt.length()
		_res_counts[r].text = txt
		var ca := 1.0 if n > 0 else 0.5                        # empty but known: dimmed, still there
		if _res_chips[r].modulate.a != ca:
			_res_chips[r].modulate.a = ca
		if n > 0:
			_res_seen[r] = true
		if _res_chips[r].visible != _res_seen[r]:
			_res_chips[r].visible = _res_seen[r]
			relayout = true
	var t := status_text(c)
	if c.storage_free() <= 0:
		res_label.add_theme_color_override("font_color", WARN)
	else:
		res_label.remove_theme_color_override("font_color")
	if res_label.text != t:
		relayout = relayout or res_label.text.length() != t.length()
		res_label.text = t
	if relayout:                     # shrink/grow the bar to its content, kept centred
		_res_bar.reset_size()
		_res_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 3 * GameTheme.ui_scale)
	pack_box.visible = Contract.has_pack(sim)
	if pack_box.visible:
		var tot := Contract.pack_total(sim)
		var lim := maxi(1, Contract.pack_limit(sim))
		pack_label.text = "Pack %d/%d " % [tot, lim]
		_pack_bar.max_value = lim
		_pack_bar.value = tot
		if tot >= lim:
			pack_label.add_theme_color_override("font_color", WARN)
		else:
			pack_label.remove_theme_color_override("font_color")
	if panel.visible:
		show_building(sim, selected_id)

## Row 2 of the resource bar: colonists, storage (FULL!) and the hunger hint.
static func status_text(c) -> String:
	var t := "Colonists %d (%d idle)   Storage %d/%d" % [c.population(), c.idle_count(), c.stock_total(), c.capacity()]
	if c.storage_free() <= 0:
		t += "  FULL!"
	if c.productivity() < 100:
		t += "   Hungry: work %d%%" % c.productivity()
	return t

func _build_panel() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	GameTheme.set_min(panel, Vector2(125, 0))
	root.add_child(panel)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 3)
	panel.add_child(v)
	_title = _label(v, 18)
	_title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(_title, 2)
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
	_title.text = d.name + ("" if b.done else " (construction site)")
	_info.text = "\n".join(building_lines(sim, b))
	var cap := int(d.cap)
	_workers_row.visible = b.done and cap > 0
	_workers_label.text = " %d / %d " % [b.workers, cap]
	_cancel.visible = not b.done
	_hint.visible = bool(d.get("buildable", true))
	_hint.text = "Hold left click on it to take it down (refund)." if b.done else "Or hold left click on it to cancel."

static func _rname(r: int) -> String:
	return String(Defs.RES_NAMES[r])

## The building panel's info lines, driven by the building's data: each BUILDINGS key that a
## kind has adds its section (store, beds, gather, recipe, pen), so a new kind needs no UI code.
## Farm and campfire have no data key (the sim special-cases them by kind too).
static func building_lines(sim, b: Dictionary) -> Array:
	var c = sim.colony
	var d: Dictionary = Defs.BUILDINGS[b.kind]
	var lines: Array = []
	if not b.done:
		var parts: Array = []
		for r in Defs.RES_COUNT:
			if d.cost[r] > 0:
				parts.append("%d/%d %s" % [b.delivered[r], d.cost[r], _rname(r)])
		lines.append("Materials: " + (", ".join(parts) if not parts.is_empty() else "none needed"))
		lines.append("Built: %d%%" % int(100.0 * b.progress / maxi(1, int(d.build) * 100)))
		lines.append("Idle colonists haul and build.")
		return lines
	if d.has("store"):
		lines.append("Holds %d goods. Colony storage: %d/%d%s" % [int(d.store), c.stock_total(), c.capacity(),
			"  FULL" if c.storage_free() <= 0 else ""])
	if d.has("beds"):
		var beds := int(d.beds)
		var used := 0
		for a in c.agents:
			used += int(a.sh == b.id)
		lines.append("Beds used: %d/%d%s" % [used, beds, "  (sheltering now)" if sim.shelter_call() else "  (nights and storms)"])
		lines.append("Colony: %d colonists, %d beds" % [c.population(), c.housing_capacity()])
	if d.has("gather"):
		var got: Array = []
		for tt in d.gather:
			if Defs.GATHER.has(tt):
				var nm := _rname(int(Defs.GATHER[tt][0]))
				if not got.has(nm):
					got.append(nm)
		lines.append("Gathers %s within %d tiles." % [" and ".join(got), int(d.get("radius", 0))])
	if b.kind == "farm":
		var grow := 0
		var ripe := 0
		for tk in b.field:
			var p := Defs.key_tile(tk)
			var tt: int = sim.world.tile(p.x, p.y)
			grow += int(tt == Defs.Terrain.CROP)
			ripe += int(tt == Defs.Terrain.RIPE)
		lines.append("Fields %d: %d growing, %d ripe" % [b.field.size(), grow, ripe])
		if c.grows_wheat():
			lines.append("Harvests: wheat (mill + bakery staffed, colony wheat %d/%d)" % [int(c.stock[Defs.Res.WHEAT]), Defs.WHEAT_TARGET])
		else:
			lines.append("Harvests: food (wheat needs a staffed mill + bakery)")
	if b.kind == "campfire":
		lines.append("Keeps colonists within %d tiles warm at night." % Defs.WARM_RADIUS)
		lines.append("Night creatures won't enter its light (%d tiles)." % Defs.LIGHT_RADIUS)
	if d.has("recipe"):
		var rc: Dictionary = d.recipe
		var i_r := int(rc["in"])
		var o_r := int(rc["out"])
		lines.append("%s waiting: %d/%d (+%d coming)" % [_rname(i_r).capitalize(), int(b.inp[i_r]),
			int(rc.get("cap", Defs.SAWMILL_INPUT_CAP)), int(b.inp_inc[i_r])])
		lines.append("%d %s -> %d %s (%.0f s per worker)" % [int(rc.in_n), _rname(i_r), int(rc.out_n), _rname(o_r),
			float(rc.ticks) / Defs.TICK_RATE])
		if int(b.inp[i_r]) + int(b.inp_inc[i_r]) < int(rc.in_n) and int(c.stock[i_r]) < int(rc.in_n):
			lines.append("Needs %s in storage." % _rname(i_r))
	if d.has("pen"):
		var herd := int(b.get("herd", 0))
		var pen := int(d.pen)
		var inc := int(b.get("herd_inc", 0))
		lines.append("Sheep: %d/%d in the pen%s" % [herd, pen, "  (+%d being led in)" % inc if inc > 0 else ""])
		lines.append("Fleeces ready: %d/%d" % [int(b.get("fleece", 0)), Defs.FLEECE_CAP])
		if herd >= 2 and herd + inc < pen:
			lines.append("Next lamb in ~%d s" % ceili(float(Defs.BREED_SECONDS - int(b.get("breed", 0))) / (herd / 2)))
		if herd > 0 and int(b.get("fleece", 0)) < Defs.FLEECE_CAP:
			lines.append("Next fleece in ~%d s" % ceili(float(Defs.WOOL_GROW_SECONDS - int(b.get("wool_t", 0))) / herd))
	var held: Array = []
	for r in Defs.RES_COUNT:
		if b.out[r] > 0:
			held.append("%d %s" % [b.out[r], _rname(r)])
	if not held.is_empty():
		lines.append("Waiting for haulers: " + ", ".join(held))
	return lines

func set_tip(text: String, at: Vector2, ok: bool) -> void:
	_tip_box.visible = text != ""
	tip.text = text
	_tip_box.reset_size()
	tip.add_theme_color_override("font_color", Color(0.2, 0.42, 0.12) if ok else WARN)
	_tip_box.position = tip_position(at, _tip_box.size, root.get_viewport_rect().size, _hotbar_rect())

## Where the placement tip goes: below-right of the cursor, kept fully on screen, and never over the
## bottom HUD cluster `hotbar` (near the bottom it sits just above it instead of hanging off the edge).
static func tip_position(at: Vector2, sz: Vector2, view: Vector2, hotbar: Rect2) -> Vector2:
	var m := float(GameTheme.px(2))
	var p := at + Vector2(GameTheme.px(9), GameTheme.px(7))
	if p.y + sz.y > view.y - m:
		p.y = at.y - sz.y - GameTheme.px(4)          # flip above the cursor
	if hotbar.size != Vector2.ZERO and Rect2(p, sz).intersects(hotbar):
		p.y = hotbar.position.y - sz.y - m
	p.x = clampf(p.x, m, maxf(m, view.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, view.y - sz.y - m))
	return p

## The bottom HUD cluster the tip must not cover: the hotbar column (item name + slots), the pack box on
## its right and the health bar mirrored on its left (survival HUD, same row as the pack box).
func _hotbar_rect() -> Rect2:
	if _hotbar_col == null or not _hotbar_col.is_visible_in_tree():
		return Rect2()
	var r := _hotbar_col.get_global_rect()
	var pr := pack_box.get_global_rect()
	var cx := r.get_center().x
	r = r.merge(pr).merge(Rect2(Vector2(2.0 * cx - pr.end.x, pr.position.y), pr.size))
	return r
