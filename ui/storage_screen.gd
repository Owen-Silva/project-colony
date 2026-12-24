extends CanvasLayer
## Storage screen (right-click a finished storage or the crate). Two columns: the hero's pack (Deposit 1 /
## Deposit all of a resource) and the colony stock (Take 1 / Take 10, clamped to the pack's free room),
## plus one big "Deposit all". Emits command Dictionaries built by Contract; main enqueues them. Before the
## stage-2 pack API exists it shows the stock read-only with a note, every button disabled.
## Citizens (lane pub-priv, a world with sim.colony.cit): the depot holds public goods and families' goods, and Take
## only ever gets the public share (Colony.withdraw). So the Storage column's count is the public share (what Take can
## get; Take is off at 0), a cell beside it shows the families' share with the crest Family chip (in the crest red,
## blank at 0), and a key under the column head shows the brass Public and crest Family chips (game/art/own_marks.gd,
## the same marks the world draws). Made the first time citizens are on; with citizens off the screen is as before.

signal command(cmd: Dictionary)
signal closed
signal building_pressed(id: int)   # v030-clicks 1: main closes this screen and opens the building's own panel (upgrade)

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Inventory = preload("res://ui/inventory.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

const FIT_MARGIN := 4                # art px kept clear above and below the panel (and above the menu bar)
const MIN_ROWS := 40                 # art px of rows each list keeps on a very short screen
const KEY_PUBLIC := "Public: yours to take"       # lane pub-priv: the key under the Storage head
const KEY_FAMILY := "Family: theirs"
const FAMILY_TIP := "Families' goods: theirs, the government can't use them. Take gets only the public goods."
const NO_PACK_NOTE := "Your pack arrives with the stage-2 update. Until then, everything you gather goes straight into storage."
# QA 1210 (sb1366 18, s1 1280 18): the line under Deposit all says why it can't (fully) work; the big button shrinks
# while the pack is empty. Storage full used to only write a log line.
const PACK_EMPTY := "Your pack is empty: nothing to deposit."
const STORE_FULL := "Storage is full: nothing in your pack fits. Build more storage."
## Lane ui-follow: storage shows free space, but it is the space kept for food (colony.room_for) and the pack holds
## no food: say so, or "583/740" next to "Storage is full" reads as a bug.
const STORE_FOOD := "No room for these goods: the last %d spaces are kept for food. Build more storage."
const STORE_SHORT := "Storage is nearly full: not all of your pack may fit."
const DEP_ALL_H := 26                            # art px: Deposit all's height (small while the pack is empty)
const DEP_ALL_SMALL_H := 17

var storage_id := 0
var root: Control
var panel: PanelContainer
var title: Label
var building_btn: Button          # v030-clicks 1: "Upgrade..." while a next level exists, else "Building"; never on the landing crate
var pack_head: Label
var store_head: Label
var note: Label
var deposit_all_btn: Button
var dep_note: Label               # why Deposit all can't (fully) work: empty pack / storage full ("" = hidden)
var _dep_small := false           # Deposit all drawn small (the pack is empty)
var pack_count: Array = []       # Label per resource
var store_count: Array = []
var dep1: Array = []             # Buttons per resource
var dep_all: Array = []
var take1: Array = []
var take10: Array = []
var row_cells: Array = []        # per resource: every cell of its row in both columns (hidden when empty)
var _sim = null
var _open := false
var pack_scroll: ScrollContainer  # QA V-4: each column's rows scroll on their own (themed bar inside the column)
var store_scroll: ScrollContainer
var _grids: Array = []            # the two row grids (pack, storage)
var _fit_key := ""                # visible rows + viewport the scroll height was fitted for
var _cols: BoxContainer           # the two lists' boxes
var _cit_on := false              # lane pub-priv: citizens on in the shown sim (public counts, family cells, the key)
var cit_key: Control              # the Public / Family key under the Storage head (made on first citizens on)
var fam_cells: Array = []         # per resource: the families' share cell (chip + count) after the Storage count
var _pub: Array = []              # per resource: the public share shown (citizens on)

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "StorageRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _fit_rows())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks never reach the world while open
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
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 6)
	panel.add_child(col)

	var top := HBoxContainer.new()
	col.add_child(top)
	title = _label(top, "Storage", 28)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	building_btn = _button(top, "Building", 15)
	building_btn.name = "BuildingPanel"
	building_btn.pressed.connect(_on_building)
	_label(top, "Esc to close", 14).modulate = Color(1, 1, 1, 0.7)

	var cols := BoxContainer.new()        # side by side; nits-3: one over the other in a very narrow window (_fit_width)
	_cols = cols
	GameTheme.set_sep(cols, 7)
	col.add_child(cols)
	var goods: Array = []          # icons come from Inventory.good_icon (placeholders for undrawn goods)
	pack_head = _column(cols, "Pack", goods, pack_count, dep1, dep_all, "Deposit 1", "Deposit all", "Pack_")
	store_head = _column(cols, "Storage", goods, store_count, take1, take10, "Take 1", "Take 10", "Store_")
	pack_scroll = _grids[0].get_parent() as ScrollContainer
	pack_scroll.name = "PackScroll"
	store_scroll = _grids[1].get_parent() as ScrollContainer
	store_scroll.name = "StoreScroll"
	for r in Defs.RES_COUNT:
		var res: String = Defs.RES_IDS[r]
		(dep1[r] as Button).pressed.connect(func(): deposit(res, 1))
		(dep_all[r] as Button).pressed.connect(func(): deposit(res, -1))
		(take1[r] as Button).pressed.connect(func(): take(res, 1))
		(take10[r] as Button).pressed.connect(func(): take(res, 10))
		(dep1[r] as Button).name = "Deposit1_" + res
		(dep_all[r] as Button).name = "DepositAll_" + res
		(take1[r] as Button).name = "Take1_" + res
		(take10[r] as Button).name = "Take10_" + res

	note = _label(col, NO_PACK_NOTE, 15)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(note, (Vector2(600, 0)) / 2.0)
	note.add_theme_color_override("font_color", Inventory.HEADING)
	deposit_all_btn = _button(col, "Deposit all", 22)
	deposit_all_btn.name = "DepositAll"
	GameTheme.set_min(deposit_all_btn, Vector2(0, DEP_ALL_H))
	deposit_all_btn.pressed.connect(deposit_everything)
	dep_note = _label(col, "", 15)
	dep_note.name = "DepositNote"
	dep_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(dep_note, Vector2(300, 0))
	dep_note.add_theme_color_override("font_color", Inventory.HEADING)
	dep_note.visible = false
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_fit_rows)

# --- Public API --------------------------------------------------------------------------------

func open(sim, p_storage_id: int) -> void:
	storage_id = p_storage_id
	_open = true
	root.visible = true
	refresh(sim)
	if deposit_all_btn.is_inside_tree():
		for btn in [deposit_all_btn] + take1 + dep1:
			if not (btn as Button).disabled:
				(btn as Button).grab_focus()
				break

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	var f: Control = root.get_viewport().gui_get_focus_owner() if root.is_inside_tree() else null
	if f != null and root.is_ancestor_of(f):
		f.release_focus()
	closed.emit()

func is_open() -> bool:
	return _open

func _on_building() -> void:
	building_pressed.emit(storage_id)

## v021-check: the tooltip showing over this screen (e.g. Deposit all's "Storage is full..." or a Family cell's), or
## null. Godot's viewport takes Esc for itself while a tooltip shows (it hides the tooltip and marks the key handled),
## so "Esc to close" needed a second press after resting the mouse on Deposit all (checklist r1/r4, storage lane).
## The popup is a child of the control it belongs to (Viewport._gui_show_tooltip), so only this screen is searched.
func shown_tooltip() -> PopupPanel:
	return tooltip_in(root) if _open and root.is_inside_tree() else null

## The same for any screen: `top` = the node all of it hangs under.
static func tooltip_in(top: Node) -> PopupPanel:
	var todo: Array[Node] = [top]
	while not todo.is_empty():
		var n: Node = todo.pop_back()
		var pp := n as PopupPanel
		if pp != null and pp.visible and pp.theme_type_variation == &"TooltipPanel":
			return pp
		todo.append_array(n.get_children(true))
	return null

## v021-check: free the tooltip showing over this screen (true if there was one). Freed, not hidden: the viewport
## clears its tooltip pointer when the popup is deleted, so no later Esc is taken for a hidden tooltip either.
func drop_tooltip() -> bool:
	return free_tooltip(shown_tooltip())

static func free_tooltip(pp: PopupPanel) -> bool:
	if pp == null:
		return false
	pp.hide()
	pp.queue_free()
	return true

func refresh(sim) -> void:
	_sim = sim
	if sim == null:
		return
	var c = Contract.colony(sim)
	if NoColony.cover(panel.get_child(0) as Container, c == null):
		return
	var b = c.building(storage_id)
	var kind := String(b.kind) if b != null else "storage"
	title.text = Levels.name_of(b) if b != null and Defs.has_kind(kind) else "Storage"
	building_btn.visible = b != null and Levels.has_levels(kind)
	if building_btn.visible:
		building_btn.text = "Upgrade..." if Levels.valid_level(kind, Levels.lv(b) + 1) else "Building"
	var has := Contract.has_pack(sim)
	var total := Contract.pack_total(sim)
	var limit := Contract.pack_limit(sim)
	var room := maxi(0, limit - total)
	pack_head.text = "Pack  %d/%d" % [total, limit] if has else "Pack"
	store_head.text = "Storage  %d/%d" % [int(c.stock_total()), int(c.capacity())]
	note.visible = not has
	var pk := Contract.pack(sim)          # MY pack, read once (Contract.pack_amount reads pid 0)
	_apply_cit(sim)
	var fit := 0                          # pack goods storage has room for (each kind alone; room is shared)
	for r in Defs.RES_COUNT:
		var p := int(pk.get(Defs.RES_IDS[r], 0))
		if has and p > 0:
			fit += mini(p, int(c.room_for(r)))
		var s := int(c.stock[r])
		var show := p > 0 or s > 0 or r < 4    # the four basics always show
		for cell in row_cells[r]:
			(cell as Control).visible = show
		var t := s                             # what Take can get: all of it, or the public share with citizens
		if _cit_on:
			t = clampi(UiApi.cit(sim).public_stock(r), 0, s)
			_pub[r] = t
			var fc: Control = fam_cells[r]
			fc.visible = show
			var fam := s - t
			var fl := fc.get_node("Word") as Label
			if fl.text != str(fam):
				fl.text = str(fam)
			fc.modulate.a = 1.0 if fam > 0 else 0.0       # blank at 0 (the cell keeps the grid's columns)
		(pack_count[r] as Label).text = str(p) if has else "-"
		(store_count[r] as Label).text = str(t)
		(dep1[r] as Button).disabled = not has or p <= 0
		(dep_all[r] as Button).disabled = not has or p <= 0
		(take1[r] as Button).disabled = not has or t <= 0 or room <= 0
		(take10[r] as Button).disabled = not has or t <= 0 or room <= 0
	deposit_all_btn.disabled = not has or total <= 0
	var dn := ""
	if has and total <= 0:
		dn = PACK_EMPTY
	elif has and fit <= 0:
		var kept := mini(maxi(0, int(c.storage_free())), maxi(0, int(c.food_room()) - int(c.food_stored())))
		dn = STORE_FOOD % kept if kept > 0 else STORE_FULL
	elif has and (fit < total or total > int(c.storage_free())):
		dn = STORE_SHORT
	if dep_note.text != dn:
		dep_note.text = dn
		dep_note.visible = dn != ""
		deposit_all_btn.tooltip_text = "" if dn == PACK_EMPTY else dn
	var small := has and total <= 0
	if small != _dep_small:
		_dep_small = small
		GameTheme.set_font(deposit_all_btn, 1 if small else 2)
		GameTheme.set_min(deposit_all_btn, Vector2(0, DEP_ALL_SMALL_H if small else DEP_ALL_H))
		deposit_all_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if small else Control.SIZE_FILL
	_fit_rows()
	for arr in [dep1, dep_all, take1, take10, [deposit_all_btn]]:
		for btn in arr:
			(btn as Button).focus_mode = Control.FOCUS_NONE if (btn as Button).disabled else Control.FOCUS_ALL

## Pack -> storage: n of one resource (id, name or index), clamped to what the pack holds; n -1 = all of it.
func deposit(res, n: int) -> void:
	var r := Defs.res_index(res)
	if not Contract.has_pack(_sim) or r < 0:
		return
	var have := int(Contract.pack(_sim).get(Defs.RES_IDS[r], 0))   # MY pack (pack_amount reads pid 0)
	if have <= 0:
		return
	if n >= 0:
		n = mini(n, have)
	if n != 0:
		command.emit(Contract.pack_deposit(int(_sim.tick), storage_id, String(Defs.RES_IDS[r]), n))

## Everything in the pack -> storage (res "", n -1).
func deposit_everything() -> void:
	if not Contract.has_pack(_sim):
		return
	if Contract.pack_total(_sim) > 0:
		command.emit(Contract.pack_deposit(int(_sim.tick), storage_id, "", -1))

## Storage -> pack: n of one resource (id, name or index), clamped to the stock and the pack's free room.
func take(res, n: int) -> void:
	var r := Defs.res_index(res)
	if not Contract.has_pack(_sim) or r < 0 or not Contract.has_colony(_sim):
		return
	res = String(Defs.RES_IDS[r])
	var room := Contract.pack_limit(_sim) - Contract.pack_total(_sim)
	n = mini(n, mini(room, int(_pub[r]) if _cit_on else int(Contract.colony(_sim).stock[r])))
	if n > 0:
		command.emit(Contract.pack_withdraw(int(_sim.tick), storage_id, String(res), n))

## Lane pub-priv: citizens on / off for the shown sim changed: the key, the family cells and the Storage grid's columns
## follow (a bool compare otherwise; refresh() calls it). The nodes are made the first time citizens are on.
func _apply_cit(sim) -> void:
	var on := UiApi.on(sim)
	if on == _cit_on:
		return
	_cit_on = on
	if on and cit_key == null:
		_make_cit_marks()
	if cit_key != null:
		cit_key.visible = on
		for fc in fam_cells:
			(fc as Control).visible = on
	(_grids[1] as GridContainer).columns = 6 if on else 5
	_fit_key = ""

func _make_cit_marks() -> void:
	var key := VBoxContainer.new()       # stacked: side by side they'd be wider than the column
	key.name = "CitKey"
	GameTheme.set_sep(key, 1)
	key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key.add_child(Inventory.own_key(true, KEY_PUBLIC))
	key.add_child(Inventory.own_key(false, KEY_FAMILY))
	var v := store_head.get_parent()
	v.add_child(key)
	v.move_child(key, store_head.get_index() + 1)
	cit_key = key
	var grid := _grids[1] as GridContainer
	_pub.resize(Defs.RES_COUNT)
	_pub.fill(0)
	for r in Defs.RES_COUNT:
		var fc := Inventory.own_key(false, "0")
		fc.name = "Family_" + String(Defs.RES_IDS[r])
		fc.mouse_filter = Control.MOUSE_FILTER_PASS
		fc.tooltip_text = FAMILY_TIP
		var c := store_count[r] as Control
		grid.add_child(fc)
		grid.move_child(fc, c.get_index() + 1)
		fam_cells.append(fc)

# --- Building helpers ---------------------------------------------------------------------------

func _column(parent: Control, head: String, goods: Array, counts: Array, a: Array, b: Array,
		a_text: String, b_text: String, prefix: String) -> Label:
	var box := PanelContainer.new()
	box.theme_type_variation = &"ResourceBar"
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	parent.add_child(box)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 4)
	box.add_child(v)
	var h := _label(v, head, 20)
	h.add_theme_color_override("font_color", Inventory.HEADING)
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	v.add_child(sc)
	sc.add_child(grid)
	_grids.append(grid)
	for r in Defs.RES_COUNT:
		if row_cells.size() <= r:
			row_cells.append([])
		var first := grid.get_child_count()
		var icon := TextureRect.new()
		icon.texture = Inventory.good_icon(r)
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		GameTheme.set_min(icon, (Vector2(28, 28)) / 2.0)
		grid.add_child(icon)
		var nm := _label(grid, String(Defs.RES_NAMES[r]).capitalize(), 17)
		GameTheme.set_min(nm, (Vector2(92, 0)) / 2.0)
		var c := _label(grid, "0", 19)
		GameTheme.set_min(c, (Vector2(44, 0)) / 2.0)
		c.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		c.name = prefix + String(Defs.RES_IDS[r])
		counts.append(c)
		a.append(_button(grid, a_text, 15))
		b.append(_button(grid, b_text, 15))
		for i in range(first, grid.get_child_count()):
			row_cells[r].append(grid.get_child(i))
	return h

func _label(parent: Control, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1 if size < 22 else 2)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l

func _button(parent: Control, text: String, size: int) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1 if size < 22 else 2)
	GameTheme.set_min(b, (Vector2(0, 34)) / 2.0)
	parent.add_child(b)
	return b

## nits-3: what the fit depends on. Taken again after _fit_width, so a page that is already narrow stays as it is.
func _state(vp: Vector2, want: float) -> String:
	return "%s|%d|%d|%d" % [vp, int(want), int(_other()), int(panel.get_combined_minimum_size().x)]

## Height of the page without its lists' rows.
func _other() -> float:
	return panel.get_combined_minimum_size().y - pack_scroll.custom_minimum_size.y - (store_scroll.custom_minimum_size.y if _cols.vertical else 0.0)

## nits-3: a window narrower than the page: first closer columns (1024x768 is 512 art px across, the page 518), then the
## pack's list over the storage's (a phone). Any other window keeps the desktop page.
func _fit_width(vp: Vector2, k: float) -> void:
	var room := vp.x - 2.0 * FIT_MARGIN * k
	_cols.vertical = false
	for step in 3:
		for g: GridContainer in _grids:
			g.add_theme_constant_override("h_separation", 4 if step == 1 else 8)
		_cols.vertical = step == 2
		if vp.x < 320.0 or panel.get_combined_minimum_size().x <= room:      # under 320: a stub window (tests)
			return

## Height of the two lists' scrolls: all rows when they fit the screen above the menu bar, else what's left of it
## (15 resources don't fit 720p or 1080p). The root stops at the bar's reserve (as GameMenuBar.fit_above: the bar stays
## visible and clickable; a menu key closes this screen). Recomputed only when the rows or the screen change.
func _fit_rows() -> void:
	if not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GameTheme.scale_for(vp))
	var want := maxf(_grids[0].get_combined_minimum_size().y, _grids[1].get_combined_minimum_size().y)
	var key := _state(vp, want)
	if key == _fit_key:
		return
	_fit_width(vp, k)
	_fit_key = _state(vp, want)
	var lists := 2.0 if _cols.vertical else 1.0
	var other := _other()
	var reserve := GameMenuBar.reserve_px(vp)
	root.offset_bottom = -reserve
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	var h := floorf(clampf(avail / lists, minf(want, MIN_ROWS * k), want))
	for sc: ScrollContainer in [pack_scroll, store_scroll]:
		sc.custom_minimum_size = Vector2(0, h)
		sc.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k   # themed bar, as the inventory
