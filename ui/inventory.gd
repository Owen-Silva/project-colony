extends CanvasLayer
## Inventory (E): every building in the catalog, grouped by category, plus the colony stock, the hero's
## pack (once the stage-2 pack API exists) and the 9-slot hotbar. Drag a catalog tile onto a hotbar slot to
## assign it; drag a slot onto another to swap; drag a slot off the bar (onto the catalog or the
## backdrop) to clear it. Shift-click, double-click or Enter on a tile = first empty slot; hovering (or
## focusing) a tile and pressing 1-9 puts it in that slot. Never writes the sim: main listens to
## slot_assigned and owns the real hotbar.

signal slot_assigned(slot: int, id: String)    # id "" = cleared
signal closed

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Art = preload("res://game/art/art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")

const SLOTS := 9
const TILE := Vector2(96, 82)    # catalog tile (screen px at ui_scale 2; min width, long names widen it)
## Section headings on parchment: palette BRASS[0], dark brown, ~7.6:1 on the cream (the old pale amber was ~1:1).
const HEADING := Color("#5e3424")
const SEP := "  |  "             # ASCII separator: the pixel font has no middle dot (it drew as tofu)
const MARGIN := Vector2(16, 10)  # art px kept clear around the panel
const MAX_ART := Vector2(720, 400)   # panel cap in art px (ultra-wide screens)
const SCROLLBAR_W := 8           # catalog scrollbar width in art px (the theme art is 8 px wide)
const SLOT_NAME_W := 30          # art px a hotbar slot name may use (slot 34, frame 2 each side)

var hotbar: Array = ["", "", "", "", "", "", "", "", ""]:
	set(v):
		hotbar = _norm(v)
		_sync_hotbar()
var selected := -1               # optional: main may set the selected hotbar slot (highlighted)

var root: Control
var panel: PanelContainer
var catalog_box: HFlowContainer
var scroll: ScrollContainer      # the catalog viewport (fills the panel; scrollbar when it overflows)
var slots: Array = []            # PanelContainer per hotbar slot
var tiles := {}                  # building id -> its catalog tile
var tip: PanelContainer
var _slot_icons: Array = []
var _slot_names: Array = []
var _stock_labels: Array = []
var _cap_label: Label
var _pack_box: Control
var _pack_head: Label
var _pack_labels: Array = []
var _tip_name: Label
var _tip_cost: Label
var _tip_desc: Label
var _hover_id := ""
var _open := false
var _sim = null
var _flows: Array = []           # per-category tile flows (separations rescaled in fit_to)

static var _icons := {}
static var _goods: Array = []

## Placeholder colours for goods/buildings the ArtSet doesn't draw yet (Art.PENDING_*).
const GOOD_COLORS := {"wheat": Color8(232, 190, 80), "flour": Color8(240, 234, 214), "bread": Color8(196, 130, 66),
	"wool": Color8(236, 228, 206), "cloth": Color8(86, 128, 196), "meat": Color8(206, 82, 82), "cut_stone": Color8(176, 178, 186)}
const CAT_COLORS := {"Housing": Color8(176, 120, 74), "Storage": Color8(150, 104, 62), "Survival": Color8(214, 120, 60),
	"Gathering": Color8(96, 140, 76), "Food": Color8(200, 150, 70), "Industry": Color8(110, 116, 150)}

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "InventoryRoot"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.set_drag_forwarding(Callable(), _can_drop_clear, _drop_clear)   # drag a slot off the bar = clear
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.45)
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
	panel.set_drag_forwarding(Callable(), _can_drop_clear, _drop_clear)
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 6)
	panel.add_child(col)

	var top := HBoxContainer.new()
	col.add_child(top)
	_label(top, "Inventory", 28)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	var hint := _label(top, "Drag onto the hotbar" + SEP + "Shift-click: first free slot" + SEP + "E to close", 14)
	hint.modulate = Color(1, 1, 1, 0.75)

	var mid := HBoxContainer.new()
	GameTheme.set_sep(mid, 7)
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(mid)
	scroll = ScrollContainer.new()             # fills what the panel has left; fit_to() sizes the panel to the screen
	scroll.name = "CatalogScroll"
	GameTheme.set_min(scroll, Vector2(120, 60))
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.set_drag_forwarding(Callable(), _can_drop_clear, _drop_clear)
	mid.add_child(scroll)
	catalog_box = HFlowContainer.new()       # category blocks flow side by side, then wrap
	catalog_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(catalog_box)
	_build_catalog()

	var side := VBoxContainer.new()
	GameTheme.set_min(side, (Vector2(300, 0)) / 2.0)
	GameTheme.set_sep(side, 6)
	mid.add_child(side)
	var goods: Array = []          # icons: good_icon(r)
	var stock_box := _side_box(side)
	var stock_head := HBoxContainer.new()      # "Colony stock ........ stored / capacity" on one line (saves a row)
	stock_box.add_child(stock_head)
	_label(stock_head, "Colony stock", 20).add_theme_color_override("font_color", HEADING)
	_cap_label = _label(stock_head, "", 15)
	_cap_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cap_label.modulate = Color(1, 1, 1, 0.8)
	var stock_grid := _res_grid(stock_box)
	for r in Defs.RES_COUNT:                   # every resource always listed here (zero = dimmed), see refresh()
		_stock_labels.append(_res_row(stock_grid, goods, r))
	var pack_panel := _side_box(side)
	_pack_box = pack_panel.get_parent() as Control
	_pack_head = _label(pack_panel, "Pack", 20)
	_pack_head.add_theme_color_override("font_color", HEADING)
	var pack_grid := _res_grid(pack_panel)
	for r in Defs.RES_COUNT:
		_pack_labels.append(_res_row(pack_grid, goods, r))

	var bar_row := CenterContainer.new()
	col.add_child(bar_row)
	var bar := PanelContainer.new()
	bar.theme_type_variation = &"SlotBar"
	bar_row.add_child(bar)
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 3)
	bar.add_child(row)
	for i in SLOTS:
		row.add_child(_make_slot(i))

	tip = PanelContainer.new()
	tip.theme_type_variation = &"GameTooltip"
	tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip.top_level = true
	tip.visible = false
	root.add_child(tip)
	var tv := VBoxContainer.new()
	GameTheme.set_sep(tv, 2)
	tip.add_child(tv)
	_tip_name = _label(tv, "", 18)
	_tip_name.add_theme_color_override("font_color", HEADING)
	_tip_cost = _label(tv, "", 15)
	_tip_desc = _label(tv, "", 14)
	_tip_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(_tip_desc, (Vector2(250, 0)) / 2.0)
	root.visible = false
	_sync_hotbar()
	fit_to(Vector2(1280, 720))

func _ready() -> void:
	get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()

func _on_viewport_resized() -> void:
	fit_to(get_viewport().get_visible_rect().size)

## Size the panel to the screen `vp` (minus MARGIN, capped at MAX_ART) so the catalog fills it, and set
## the art-px spacings that the theme scaler doesn't cover. The catalog scrolls (themed bar) when it overflows.
func fit_to(vp: Vector2) -> void:
	var k := GameTheme.scale_for(vp)
	var art := (vp / float(k) - MARGIN * 2.0).min(MAX_ART).max(Vector2.ZERO)
	panel.custom_minimum_size = (art * k).floor()
	scroll.get_v_scroll_bar().custom_minimum_size.x = SCROLLBAR_W * k
	catalog_box.add_theme_constant_override("h_separation", 11 * k)
	catalog_box.add_theme_constant_override("v_separation", 6 * k)
	for f: HFlowContainer in _flows:
		f.add_theme_constant_override("h_separation", 4 * k)
		f.add_theme_constant_override("v_separation", 4 * k)
	for i in _slot_names.size():
		var ic := _slot_icons[i] as TextureRect
		ic.offset_left = 3 * k; ic.offset_top = 2 * k; ic.offset_right = -3 * k; ic.offset_bottom = -6 * k
		var nm := _slot_names[i] as Label
		var pad := 2       # the slot content box is 26 art wide; the name may also use the frame inner edge (SLOT_NAME_W = 30)
		nm.offset_left = -pad * k; nm.offset_right = pad * k
		nm.offset_top = -9 * k; nm.offset_bottom = k

# --- Public API --------------------------------------------------------------------------------

func open(sim) -> void:
	_open = true
	if is_inside_tree():
		_on_viewport_resized()
	root.visible = true
	tip.visible = false
	_hover_id = ""
	_sync_hotbar()
	refresh(sim)

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	tip.visible = false
	_hover_id = ""
	var f: Control = root.get_viewport().gui_get_focus_owner() if root.is_inside_tree() else null
	if f != null and root.is_ancestor_of(f):
		f.release_focus()
	closed.emit()

func is_open() -> bool:
	return _open

func refresh(sim) -> void:
	_sim = sim
	if sim == null:
		return
	for r in Defs.RES_COUNT:
		_show_amount(_stock_labels[r], r, int(sim.colony.stock[r]), true)
	_cap_label.text = "%d / %d" % [int(sim.colony.stock_total()), int(sim.colony.capacity())]
	var has := Contract.has_pack(sim)
	_pack_box.visible = has
	if has:
		_pack_head.text = "Pack  %d/%d" % [Contract.pack_total(sim), Contract.pack_limit(sim)]
		for r in Defs.RES_COUNT:
			_show_amount(_pack_labels[r], r, Contract.pack_amount(sim, r))

## Drop handler for hotbar slot `slot`. data = {"from": "catalog", "id"} or {"from": "hotbar", "slot", "id"}.
func drop_on_slot(slot: int, data) -> void:
	if not (data is Dictionary) or slot < 0 or slot >= SLOTS:
		return
	match String(data.get("from", "")):
		"catalog":
			_assign(slot, String(data.get("id", "")))
		"hotbar":
			var from := int(data.get("slot", -1))
			if from < 0 or from >= SLOTS or from == slot:
				return
			var a := String(hotbar[from])
			var b := String(hotbar[slot])
			_assign(slot, a)
			_assign(from, b)

## Drop handler for everything that is not a slot (catalog, panel, backdrop): a slot dragged here is cleared.
func drop_on_catalog(data) -> void:
	if data is Dictionary and String(data.get("from", "")) == "hotbar":
		_assign(int(data.get("slot", -1)), "")

## Puts `id` in the first empty slot; returns the slot, or -1 when the bar is full.
func quick_assign(id: String) -> int:
	for i in SLOTS:
		if String(hotbar[i]) == "":
			_assign(i, id)
			return i
	return -1

# --- Input -------------------------------------------------------------------------------------

func _input(ev: InputEvent) -> void:
	if not _open:
		return
	# Keyboard: the first arrow/Tab press puts the cursor on the first tile (nothing is focused on open,
	# so a mouse player never sees a stray highlight).
	if ev is InputEventKey and ev.is_pressed() and _focus_in_screen() == null:
		for a in ["ui_left", "ui_right", "ui_up", "ui_down", "ui_focus_next", "ui_focus_prev"]:
			if ev.is_action_pressed(a):
				var first := _first_tile()
				if first != null:
					first.grab_focus()
					get_viewport().set_input_as_handled()
				return
	if _hover_id == "":
		return
	var k := ev as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode >= KEY_1 and k.keycode <= KEY_9:
		_assign(int(k.keycode - KEY_1), _hover_id)
		get_viewport().set_input_as_handled()

func _on_tile_input(ev: InputEvent, id: String) -> void:
	var mb := ev as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and (mb.double_click or mb.shift_pressed):
		quick_assign(id)
		root.accept_event()
		return
	if ev.is_action_pressed("ui_accept"):
		quick_assign(id)
		root.accept_event()

func _on_slot_input(ev: InputEvent, i: int) -> void:
	var k := ev as InputEventKey
	if k != null and k.pressed and (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE):
		_assign(i, "")
		root.accept_event()
		return
	var mb := ev as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		_assign(i, "")       # right-click a slot clears it too
		root.accept_event()

# --- Drag and drop -----------------------------------------------------------------------------

func _drag_catalog(_at: Vector2, id: String):
	var t: Control = tiles.get(id)
	if t != null:
		t.set_drag_preview(_preview(id))
	tip.visible = false
	return {"from": "catalog", "id": id}

func _drag_slot(_at: Vector2, i: int):
	var id := String(hotbar[i])
	if id == "":
		return null
	(slots[i] as Control).set_drag_preview(_preview(id))
	tip.visible = false
	return {"from": "hotbar", "slot": i, "id": id}

func _can_drop_slot(_at: Vector2, data) -> bool:
	return data is Dictionary and ["catalog", "hotbar"].has(String(data.get("from", "")))

func _can_drop_clear(_at: Vector2, data) -> bool:
	return data is Dictionary and String(data.get("from", "")) == "hotbar"

func _drop_clear(_at: Vector2, data) -> void:
	drop_on_catalog(data)

# --- Internals ---------------------------------------------------------------------------------

func _assign(slot: int, id: String) -> void:
	if slot < 0 or slot >= SLOTS:
		return
	hotbar[slot] = id
	_sync_hotbar()
	slot_assigned.emit(slot, id)

func _norm(v) -> Array:
	var out: Array = []
	for i in SLOTS:
		out.append(String(v[i]) if v is Array and i < v.size() and v[i] != null else "")
	return out

func _sync_hotbar() -> void:
	if slots.size() < SLOTS:
		return
	for i in SLOTS:
		var id := String(hotbar[i])
		(_slot_icons[i] as TextureRect).texture = icon(id) if id != "" else null
		var e := Contract.entry(id) if id != "" else {}
		var full := String(e.get("name", id))
		(_slot_names[i] as Label).text = short_label(full)
		(slots[i] as PanelContainer).theme_type_variation = &"SlotSelected" if i == selected else &"Slot"
		(slots[i] as Control).tooltip_text = full if short_label(full) != full else ""

func _focus_in_screen() -> Control:
	if not root.is_inside_tree():
		return null
	var f := root.get_viewport().gui_get_focus_owner()
	return f if f != null and root.is_ancestor_of(f) else null

func _first_tile() -> Control:
	for e in Contract.catalog():
		if tiles.has(String(e.id)):
			return tiles[String(e.id)]
	return null

func _build_catalog() -> void:
	var cats: Array = []
	var by_cat := {}
	for e in Contract.catalog():
		var c := String(e.get("category", "Buildings"))
		if not by_cat.has(c):
			by_cat[c] = []
			cats.append(c)
		by_cat[c].append(e)
	for c in cats:
		var block := VBoxContainer.new()
		GameTheme.set_sep(block, 2)
		catalog_box.add_child(block)
		var h := _label(block, c, 19)
		h.name = "Heading_" + c
		h.add_theme_color_override("font_color", HEADING)
		var flow := HFlowContainer.new()
		_flows.append(flow)
		var n: int = mini(by_cat[c].size(), 5)
		var w := 0.0                       # the block is as wide as its first 5 tiles, so tiles never wrap early
		for j in n:
			w += tile_width(String(by_cat[c][j].get("name", by_cat[c][j].id)))
		GameTheme.set_min(flow, Vector2(w + (n - 1) * 4, 0))
		block.add_child(flow)
		for e in by_cat[c]:
			flow.add_child(_make_tile(e))

func _make_tile(e: Dictionary) -> Control:
	var id := String(e.id)
	var t := PanelContainer.new()
	t.name = "Tile_" + id
	t.theme_type_variation = &"Slot"
	GameTheme.set_min(t, Vector2(tile_width(String(e.get("name", id))), TILE.y / 2.0))
	t.focus_mode = Control.FOCUS_ALL
	t.mouse_filter = Control.MOUSE_FILTER_STOP
	t.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.add_child(v)
	var ic := TextureRect.new()
	ic.texture = icon(id)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GameTheme.set_min(ic, (Vector2(44, 44)) / 2.0)
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(ic)
	var n := _label(v, String(e.get("name", id)), 14)
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.set_drag_forwarding(_drag_catalog.bind(id), _can_drop_clear, _drop_clear)
	t.gui_input.connect(_on_tile_input.bind(id))
	t.mouse_entered.connect(_hover.bind(id, t))
	t.focus_entered.connect(_hover.bind(id, t))
	t.mouse_exited.connect(_unhover.bind(id))
	t.focus_exited.connect(_unhover.bind(id))
	tiles[id] = t
	return t

## Width a Label really takes for `text` in art px at the 1x font (each glyph advances its width + 1).
static func label_width(text: String) -> int:
	return PixelFont.text_width(text) + 1

## Catalog tile width in art px: TILE, or wider so the whole name shows (Slot frame 4 + 1 px air each side).
static func tile_width(name: String) -> float:
	return maxf(TILE.x / 2.0, label_width(name) + 9)

## A hotbar-slot label that fits `max_w` art px: the name, else its first word, else that word cut + ".".
## The slot's tooltip carries the full name. Default 1 px under SLOT_NAME_W: a name that fills the label
## exactly loses its last pixel column to the clip.
static func short_label(name: String, max_w: int = SLOT_NAME_W - 1) -> String:
	if label_width(name) <= max_w:
		return name
	var word := name.split(" ")[0]
	if label_width(word) <= max_w:
		return word
	while word.length() > 1 and label_width(word + ".") > max_w:
		word = word.left(-1)
	return word + "."

func _make_slot(i: int) -> Control:
	var s := PanelContainer.new()
	s.name = "Slot%d" % (i + 1)
	s.theme_type_variation = &"Slot"
	GameTheme.set_min(s, (Vector2(68, 68)) / 2.0)
	s.focus_mode = Control.FOCUS_ALL
	s.mouse_filter = Control.MOUSE_FILTER_STOP
	var stack := Control.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.add_child(stack)
	var ic := TextureRect.new()
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var k := GameTheme.px(1)
	ic.offset_left = 3 * k; ic.offset_top = 2 * k; ic.offset_right = -3 * k; ic.offset_bottom = -6 * k
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(ic)
	var num := _label(stack, str(i + 1), 14)
	num.position = Vector2(2 * k, -k)
	num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var nm := _label(stack, "", 11)
	nm.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	nm.offset_top = -9 * k; nm.offset_bottom = k
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.clip_text = true
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.set_drag_forwarding(_drag_slot.bind(i), _can_drop_slot, func(_at: Vector2, data): drop_on_slot(i, data))
	s.gui_input.connect(_on_slot_input.bind(i))
	_slot_icons.append(ic)
	_slot_names.append(nm)
	slots.append(s)
	return s

func _hover(id: String, t: Control) -> void:
	_hover_id = id
	for k in tiles:
		(tiles[k] as PanelContainer).theme_type_variation = &"SlotSelected" if k == id else &"Slot"
	var e := Contract.entry(id)
	_tip_name.text = String(e.get("name", id))
	_tip_cost.text = "Cost: " + cost_text(e.get("cost", []))
	var sz = e.get("size", null)
	var size_txt := ""
	if sz is Vector2i:
		size_txt = SEP + "%dx%d tiles" % [sz.x, sz.y]
	_tip_cost.text += size_txt
	_tip_desc.text = String(e.get("desc", ""))
	_tip_desc.visible = _tip_desc.text != ""
	tip.reset_size()
	tip.visible = true
	var r := t.get_global_rect()
	var ms := tip.get_combined_minimum_size()
	var vp := root.get_viewport_rect().size if root.is_inside_tree() else Vector2(1280, 720)
	var g := GameTheme.px(4)
	var p := Vector2(r.end.x + g, r.position.y)
	if p.x + ms.x > vp.x - g:
		p.x = r.position.x - ms.x - g
	p.y = clampf(p.y, g, vp.y - ms.y - g)
	tip.position = p

func _unhover(id: String) -> void:
	if tiles.has(id) and not (tiles[id] as Control).has_focus():
		(tiles[id] as PanelContainer).theme_type_variation = &"Slot"
	if _hover_id == id:
		_hover_id = ""
		tip.visible = false

func _preview(id: String) -> Control:
	var p := TextureRect.new()
	p.texture = icon(id)
	p.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	p.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	p.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	p.size = Vector2(28, 28) * GameTheme.px(1)
	p.position = -p.size / 2.0
	p.modulate = Color(1, 1, 1, 0.85)
	var holder := Control.new()
	holder.add_child(p)
	return holder

func _side_box(parent: Control) -> VBoxContainer:
	var box := PanelContainer.new()
	box.theme_type_variation = &"ResourceBar"
	parent.add_child(box)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 3)
	box.add_child(v)
	return v

## Two resources per row. Tight rows (2 px apart): with 15 resources the stock and pack boxes must still fit the
## side column at 1280x720 (tests/test_uifix2.gd: scene_test_catalog_fills_panel_and_fits).
func _res_grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 14)
	g.add_theme_constant_override("v_separation", 2)
	parent.add_child(g)
	return g

## Pack: resources you carry none of are hidden (the four basics always show). Colony stock (`all`): every
## resource always shows, zero dimmed, so the box lists the whole economy.
func _show_amount(l: Label, r: int, n: int, all: bool = false) -> void:
	l.text = str(n)
	var row := l.get_parent() as Control
	row.visible = all or n > 0 or r < 4
	row.modulate.a = 0.5 if all and n == 0 else 1.0

func _res_row(parent: Control, goods: Array, r: int) -> Label:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 3)
	GameTheme.set_min(h, (Vector2(134, 0)) / 2.0)
	parent.add_child(h)
	var ic := TextureRect.new()
	ic.texture = good_icon(r)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	GameTheme.set_min(ic, (Vector2(22, 22)) / 2.0)
	h.add_child(ic)
	var nm := _label(h, String(Defs.RES_NAMES[r]).capitalize(), 15)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var c := _label(h, "0", 16)
	c.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return c

func _label(parent: Control, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1 if size < 22 else 2)
	parent.add_child(l)
	return l

## "15 logs, 8 stone" (Contract.cost_text: {res_id: n} or a per-resource Array).
static func cost_text(cost) -> String:
	return Contract.cost_text(cost)

## The building's icon (cached): the ArtSet's `icon/<kind>` (16x16 UI icon), else its
## `building/<kind>` sprite, else a placeholder (kinds the art lane hasn't drawn yet).
static func icon(id: String) -> Texture2D:
	if _icons.has(id):
		return _icons[id]
	var tex: Texture2D = art_tex("icon/" + id)
	if tex == null:
		tex = art_tex("building/" + id)
	if tex == null:
		var w := 2
		var h := 2
		var e := Contract.entry(id)
		var sz = e.get("size", null)
		if sz is Vector2i:
			w = sz.x; h = sz.y
		elif Defs.BUILDINGS.has(id):
			w = Defs.BUILDINGS[id].size.x; h = Defs.BUILDINGS[id].size.y
		tex = _placeholder_building(id, w, h)
	_icons[id] = tex
	return tex

## The good's icon: the ArtSet's `icon/<resource name>` when drawn, else a chunky outlined chip.
static func good_icon(r: int) -> Texture2D:
	if r < 0 or r >= Defs.RES_COUNT:
		return null
	if _goods.is_empty():
		for i in Defs.RES_COUNT:
			var t := art_tex("icon/" + String(Defs.RES_NAMES[i]))
			_goods.append(t if t != null else _placeholder_good(i))
	return _goods[r]

## An ArtSet sprite by name, or null when the set doesn't have it (yet).
static func art_tex(name: String) -> Texture2D:
	var s = Art.get_set()
	if s == null or not s.has(name):
		return null
	return s.tex(name)

static func _placeholder_good(r: int) -> Texture2D:
	var c: Color = GOOD_COLORS.get(String(Defs.RES_IDS[r]) if r < Defs.RES_IDS.size() else "", Color8(230, 170, 80))
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	var ink := Color8(30, 26, 32)
	for y in range(1, 7):
		for x in range(1, 7):
			var edge := x == 1 or x == 6 or y == 1 or y == 6
			var corner := (x == 1 or x == 6) and (y == 1 or y == 6)
			if not corner:
				img.set_pixel(x, y, ink if edge else (c.lightened(0.25) if y == 2 else c))
	return ImageTexture.create_from_image(img)

static func _placeholder_building(id: String, w: int, h: int) -> Texture2D:
	var e := Contract.entry(id)
	var base: Color = CAT_COLORS.get(String(e.get("category", "")), Color8(160, 120, 80))
	var px := 16
	var W := w * px
	var H := h * px
	var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
	var ink := Color8(40, 30, 26)
	var roof := base.darkened(0.35)
	for y in range(2, H - 1):
		for x in range(2, W - 2):
			var edge := x == 2 or x == W - 3 or y == 2 or y == H - 2
			img.set_pixel(x, y, ink if edge else (roof if y < H * 2 / 5 else base))
	for y in range(H * 2 / 5, H * 2 / 5 + 1):
		for x in range(2, W - 2):
			img.set_pixel(x, y, ink)
	var dw := maxi(3, W / 6)
	for y in range(H - 2 - H / 4, H - 2):
		for x in range(W / 2 - dw / 2, W / 2 + dw / 2):
			img.set_pixel(x, y, ink)
	return ImageTexture.create_from_image(img)
