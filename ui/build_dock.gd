extends PanelContainer
## Build mode's docked building picker (lane buildmode, 2026-12-06; DESIGN "Build mode"). A parchment column on the
## left edge of the screen while Build mode (key 1) is on: every building of the catalog (Contract.catalog_all(),
## the same list as the full picker on E) grouped by category, each row = icon, name and cost. A click on a row puts
## that building in the hand (picked(id) -> main.set_hand); the row of the building in hand is framed. Locked rows
## (tech not researched) are dimmed, their cost line says "Research X first", and they can't be picked.
## Lock states are recomputed on refresh() when the researched count changes, never per frame.
## Never writes the sim. Sized and placed by game/build_mode.gd (_layout): below the planet card, above the menu bar.

signal picked(id: String)

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Inventory = preload("res://ui/inventory.gd")   # its static icon() (the same building icons as the picker)

const HEADING := Color("#5e3424")    # the picker's category heading colour (dark brown on the parchment)
const LOCK_TEXT := Color("#8c2438")  # "Research X first" (palette CLOTH_RED[1])
const COST_TEXT := Color("#4a3b2c")
const LOCKED_TINT := Color(0.78, 0.72, 0.7, 0.55)
const TEXT_W_MIN := 84               # art px for the name / cost column (long costs clip; the tooltip has them)
const TEXT_W_MAX := 124
const ICON := 16                     # art px

var hand := ""                       # the building in hand (its row is framed)
var rows := {}                       # id -> row (PanelContainer)
var scroll: ScrollContainer
var list: VBoxContainer
var _costs := {}                     # id -> cost Label
var _bodies := {}                    # id -> the row's HBox (dimmed when locked)
var _cost_text := {}                 # id -> its plain cost text
var _locked := {}                    # id -> "Research X first"
var _tech_n := -1
var _text_w := TEXT_W_MIN
var _k := 0                          # ui scale the row boxes were styled for

func _init() -> void:
	name = "BuildDock"
	theme_type_variation = &"GamePanel"
	mouse_filter = Control.MOUSE_FILTER_STOP     # clicks and the wheel on the dock never reach the world
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 3)
	add_child(col)
	var title := Label.new()
	title.name = "Title"
	title.text = "BUILD"
	GameTheme.set_font(title, 2)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(title)
	scroll = ScrollContainer.new()
	scroll.name = "DockScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(scroll)
	list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(list, 2)
	scroll.add_child(list)
	var hint := Label.new()
	hint.name = "Hint"
	hint.text = "Click: place   Drag: pan\nRight-click / Esc: drop\nDel: cancel a site"
	GameTheme.set_font(hint, 1)
	hint.modulate = Color(1, 1, 1, 0.75)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(hint)
	_build_rows()

func _build_rows() -> void:
	var cats: Array = []
	var by_cat := {}
	var w := TEXT_W_MIN
	for e in Contract.catalog_all():
		var c := String(e.get("category", "Buildings"))
		if not by_cat.has(c):
			by_cat[c] = []
			cats.append(c)
		by_cat[c].append(e)
		w = maxi(w, PixelFont.text_width(String(e.get("name", e.id))) + 2)
	_text_w = mini(w, TEXT_W_MAX)
	for c in cats:
		var h := Label.new()
		h.name = "Heading_" + c
		h.text = c
		GameTheme.set_font(h, 1)
		h.add_theme_color_override("font_color", HEADING)
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		list.add_child(h)
		for e in by_cat[c]:
			list.add_child(_make_row(e))

func _make_row(e: Dictionary) -> Control:
	var id := String(e.id)
	var r := PanelContainer.new()
	r.name = "Row_" + id
	r.theme_type_variation = &"Slot"
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	r.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var hb := HBoxContainer.new()
	GameTheme.set_sep(hb, 3)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_child(hb)
	_bodies[id] = hb
	var ic := TextureRect.new()
	ic.texture = Inventory.icon(id)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GameTheme.set_min(ic, Vector2(ICON, ICON))
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(ic)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(v)
	var n := Label.new()
	n.text = String(e.get("name", id))
	GameTheme.set_font(n, 1)
	GameTheme.set_min(n, Vector2(_text_w, 0))
	n.clip_text = true
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(n)
	var cost := Label.new()
	_cost_text[id] = Contract.cost_text(e.get("cost", {}))
	cost.text = _cost_text[id]
	GameTheme.set_font(cost, 1)
	GameTheme.set_min(cost, Vector2(_text_w, 0))
	cost.clip_text = true
	cost.add_theme_color_override("font_color", COST_TEXT)
	cost.modulate = Color(1, 1, 1, 0.85)
	cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(cost)
	_costs[id] = cost
	r.tooltip_text = "%s\n%s%s" % [n.text, _cost_text[id], ("\n" + String(e.desc)) if e.has("desc") else ""]
	r.gui_input.connect(_on_row_input.bind(id))
	rows[id] = r
	return r

func _on_row_input(ev: InputEvent, id: String) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		pick(id)
		accept_event()

## A row clicked: hold that building (locked ones can't be picked).
func pick(id: String) -> void:
	if id == "" or _locked.has(id) or not rows.has(id):
		return
	picked.emit(id)

func is_locked(id: String) -> bool:
	return _locked.has(id)

## The row of `kind` framed (SlotSelected), every other one plain.
func set_hand(kind: String) -> void:
	if kind == hand:
		return
	if rows.has(hand):
		(rows[hand] as Control).theme_type_variation = &"Slot"
		_restyle(rows[hand])          # the margin override holds a copy of the old box: re-make it
	hand = kind
	if rows.has(hand):
		(rows[hand] as Control).theme_type_variation = &"SlotSelected"
		_restyle(rows[hand])

## Locks (on open and when research finishes) and the row margins for the current ui scale.
func refresh(sim) -> void:
	var n := Inventory._tech_count(sim) if sim != null else -1
	if n != _tech_n:
		_tech_n = n
		for id in rows:
			var txt := Contract.locked_text(sim, id) if sim != null else ""
			if txt != "":
				_locked[id] = txt
			else:
				_locked.erase(id)
			(_bodies[id] as Control).modulate = LOCKED_TINT if txt != "" else Color.WHITE
			var l: Label = _costs[id]
			l.text = txt if txt != "" else String(_cost_text[id])
			l.add_theme_color_override("font_color", LOCK_TEXT if txt != "" else COST_TEXT)
			(rows[id] as Control).mouse_default_cursor_shape = Control.CURSOR_ARROW if txt != "" else Control.CURSOR_POINTING_HAND
	if _k != GameTheme.ui_scale:
		_k = GameTheme.ui_scale
		for id in rows:
			_restyle(rows[id])

## Compact rows: the theme's Slot boxes with tighter content margins (re-made at each ui scale).
func _restyle(r: Control) -> void:
	var k := GameTheme.ui_scale
	r.remove_theme_stylebox_override(&"panel")
	var sb: StyleBox = r.get_theme_stylebox(&"panel")
	if sb == null:
		return
	sb = sb.duplicate()
	sb.content_margin_left = 4 * k     # clear of the Slot frame (2 art px plus its bevel)
	sb.content_margin_right = 4 * k
	sb.content_margin_top = 4 * k
	sb.content_margin_bottom = 4 * k
	r.add_theme_stylebox_override(&"panel", sb)

## Scroll so the row of `id` shows (the hand picked by E or the wheel may sit below the fold).
func show_row(id: String) -> void:
	if rows.has(id) and scroll.is_inside_tree():
		scroll.ensure_control_visible(rows[id])
