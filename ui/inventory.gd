extends CanvasLayer
## Build picker (menu bar slot 1, also E; lane menubar 2026-12-05). It was the inventory (E) with a 9-slot hotbar to
## drag buildings onto; the bar at the bottom now opens menus (ui/menu_bar.gd), so this screen PICKS: every building
## in the catalog, grouped by category (packing from lane s3b's fd04fd2, fits 1280x720..1920x1080 unscrolled), the
## colony stock and the hero's pack beside it, and a "recent" row (main's recent strip, the one in hand framed).
## A click (or Enter) on a building emits picked(id): main puts it in the hand and closes the picker. Locked
## items (tech not researched) show dimmed with a lock mark and "Research <Node> first" in the tooltip; they can't
## be picked. Lock states are recomputed on open() and when the researched count changes. The root stops
## `reserve_art` art px above the screen bottom so the menu bar stays visible and clickable under the picker.
## Citizens (lane cit-ui, a world with sim.colony.cit): a note under the hint (same header height, so the catalog keeps
## its room) says everything the player places is public; beside the title a key shows the two ownership chips of
## game/art/own_marks.gd (lane pub-priv: the brass Public banner, the crest Family pennant, the same marks the world
## draws on buildings); tiles of the kinds families build themselves (UiApi.kind_role "private" or "dual") carry the
## crest chip in their top-left corner and every tooltip says who builds the kind, in that owner's colour. Those tiles
## stay pickable (placed by the player they are public works). The key and chips are made the first time citizens are
## on (never with citizens off) and shown / hidden only when the citizens on/off state of the shown sim changes (open /
## refresh compare a cached bool); with citizens off the picker is exactly as before.
## Never writes the sim.

signal picked(id: String)      # a building was clicked (main: hold it, close the picker)
signal closed
signal picked_level(id: String, lv: int)   # v024-simp: a "Build as level:" chip: hold id at level lv (-1 = its base)

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const Tech = preload("res://sim/tech.gd")   # lane fix-screens: lock_word() (the unlocking tech's name)
const GameTheme = preload("res://ui/game_theme.gd")
const Art = preload("res://game/art/art.gd")
const Levels = preload("res://sim/levels.gd")                  # v0.2.4 wire: a leveled kind's icon at its level
const LevelsLadder = preload("res://game/art/levels_ladder.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Charter = preload("res://sim/charter.gd")   # lane th-text: the Town Hall's text in a citizens world
const NewsRoom = preload("res://ui/news_room.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")   # lane pub-priv: the Public / Family chips, words, colours

const SLOTS := 9
const TILE := Vector2(96, 82)    # catalog tile (screen px at ui_scale 2; min width, long names widen it)
## Section headings on parchment: palette BRASS[0], dark brown, ~7.6:1 on the cream (the old pale amber was ~1:1).
const HEADING := Color("#5e3424")
const SEP := "  |  "             # ASCII separator: the pixel font has no middle dot (it drew as tofu)
const MARGIN := Vector2(8, 10)   # art px kept clear around the panel (8 at the sides: room for 7 category blocks)
const HEAD_ART := 600.0          # nits-3: a window narrower than this (art px) wraps the header's hint lines
const MAX_ART := Vector2(720, 400)   # panel cap in art px (ultra-wide screens)
const SCROLLBAR_W := 8           # catalog scrollbar width in art px (the theme art is 8 px wide)
const BLOCK_GAP := 8             # art px between category blocks side by side (tiles in a block: 4)
const SLOT_NAME_W := 30          # art px a recent-slot name may use (slot 34, frame 2 each side)
const K_FROM_BIG := 1000         # polish-1210: short_num's k style starts here in a column that reaches 10k
const LOCKED_TINT := Color(0.78, 0.72, 0.7, 0.5)   # a locked tile's icon + name (the lock mark stays full)
const LOCK_TEXT := Color("#8c2438")  # "Research X first" in the tooltip (palette CLOTH_RED[1], dark on the cream)
const COST_TEXT := Color("#4a3b2c")  # the build dock's cost colour: the citizens "who builds this" tooltip line
const MORE_NOTE := "Bridges, docks, harbours, outposts: press 1 twice for Build mode."   # twice: the first 1 closes this
## With citizens on the second line is CIT_NOTE, so the first says both how to place and where docks are (play-fix 3).
const MORE_NOTE_CIT := "Click one, then place it" + SEP + "Bridges, docks, outposts: press 1 twice (Build mode)"
const CIT_NOTE := "Everything you place is public. Families build the crest-marked kinds for themselves."
const CIT_TIP := {
	"private": "Families build these for themselves: theirs are private, the government can't use them.\nYours would be public: built by the works crew or the hero from public stock.",
	"dual": "Families build these too: theirs are private.\nYours is public: built by the works crew or the hero from public stock.",
	"public": "Public work: the government's, built by the works crew or the hero from public stock."}

var recent: Array = ["", "", "", "", "", "", "", "", ""]:   # main's recent buildings ("" = none), newest first
	set(v):
		recent = _norm(v)
		_sync_recent()
var hand := ""                   # the building in hand (its recent slot is framed)
var reserve_art := 0             # art px kept free at the screen bottom (main: MenuBar.RESERVE_ART)
var _recent_row: Control

var root: Control
var panel: PanelContainer
var catalog_box: HFlowContainer
var scroll: ScrollContainer      # the catalog viewport (fills the panel; scrollbar when it overflows)
var slots: Array = []            # PanelContainer per recent slot (the row under the catalog)
var tiles := {}                  # building id -> its catalog tile
var tip: PanelContainer
var _slot_icons: Array = []
var _slot_names: Array = []
var _stock_labels: Array = []
var _cap_label: Label
var _stock_tip_key := PackedInt64Array()   # lane fix-screens: per resource (public << 32 | total) the row tip was made for
var _shown := PackedInt32Array()           # polish-1210: the stock column's shown counts (reused: no alloc per refresh)
var _modern_seen := false                  # v0.2.1: the modern goods (Res >= MODERN_FROM) join the stock column together once any is held (sticky)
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
var _locked := {}                # id -> "Research X first" for every locked catalog item
var _lock_marks := {}            # id -> its tile's lock mark (TextureRect, shown when locked)
var _lock_whys := {}             # id -> its tile's two tags, "LockNeeds" + "LockWhy" ("Needs" / the tech's name; shown when locked)
var _tile_bodies := {}           # id -> its tile's icon + name box (dimmed when locked)
var _tech_n := -1                # _menu_key the lock states were computed for (-1 = never)
var _tip_lock: Label
var _side: Control               # the stock/pack column (its width is taken off the catalog's)
var more_note: Label             # lane fs-int (f): header line 2: what lives in Build mode only (ports, outposts)
var _blocks: Array = []          # per category: {"flow": HFlowContainer, "w": Array of tile widths (art px)}
var _packed_w := -1.0            # catalog width (art px) the block shapes were packed for
var _packed_k := 0
var _last_cw := -1.0             # the last catalog width asked of _pack_blocks (a repack after a tile shows or hides)
var _modern := {}                # lane v021-simp-build: workshop id -> true for the era-gated v0.2.1 tiles (hidden till their era)
var _mines_n := -1               # landmines in the armoury the landmine tile's lock was computed for
var _fit_k := 0                  # the ui scale fit_to last sized the panel for (the scroll's px size follows it)
var _cit_on := false             # citizens on in the shown sim (the note, tags and tooltip line follow it)
var _hint: Label                 # header line 1 with citizens off: how to place (on: MORE_NOTE_CIT says it shorter)
var _cit_note: Label             # the header's citizens note (hidden with citizens off: the header keeps its size)
var _cit_key: Control            # lane pub-priv: the Public / Family chip key beside the title (made on first citizens on)
var _cit_tags := {}              # id -> its tile's crest chip (family-built kinds; made on first citizens on)
var _head_gap: Control           # nits-3: hidden in a narrow window, where the hint lines take its room and wrap
var _head: HBoxContainer         # the header row (title, key, hint column)
var _tip_cit: Label              # tooltip: who builds the kind (citizens on only)

static var _icons := {}
static var _goods: Array = []
static var _lock_tex: Texture2D
var _title: Label
var _stock_box: VBoxContainer          # lane space2: with no colony of mine it holds the one line, over my pack

## Placeholder colours for goods/buildings the ArtSet doesn't draw yet (Art.PENDING_*).
const GOOD_COLORS := {"wheat": Color8(232, 190, 80), "flour": Color8(240, 234, 214), "bread": Color8(196, 130, 66),
	"wool": Color8(236, 228, 206), "cloth": Color8(86, 128, 196), "meat": Color8(206, 82, 82), "cut_stone": Color8(176, 178, 186)}
const CAT_COLORS := {"Housing": Color8(176, 120, 74), "Storage": Color8(150, 104, 62), "Survival": Color8(214, 120, 60),
	"Gathering": Color8(96, 140, 76), "Food": Color8(200, 150, 70), "Industry": Color8(110, 116, 150),
	"Power": Color8(196, 160, 70)}

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "InventoryRoot"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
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
	_head = top
	_title = _label(top, "Build", 28)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_head_gap = gap
	var hint_col := VBoxContainer.new()        # the hint, and under it the citizens note (two 1x lines = the title's height)
	GameTheme.set_sep(hint_col, 0)
	top.add_child(hint_col)
	_hint = _label(hint_col, "Click a building to hold it" + SEP + "Click to place, right-click to drop" + SEP + "1, E or Esc closes", 14)
	_hint.modulate = Color(1, 1, 1, 0.75)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	# Lane fs-int (f): the bridges, the ports (dock, harbour) and the outpost live in Build mode's list only (an 8th
	# block breaks the unscrolled fit, and so did this note in the side column), so the header's second line says where.
	more_note = _label(hint_col, MORE_NOTE, 14)
	more_note.name = "MoreInBuildMode"
	more_note.add_theme_color_override("font_color", COST_TEXT)
	more_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cit_note = _label(hint_col, CIT_NOTE, 14)
	_cit_note.name = "CitNote"
	_cit_note.add_theme_color_override("font_color", HEADING)
	_cit_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cit_note.visible = false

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
	scroll.resized.connect(_on_scroll_resized)
	mid.add_child(scroll)
	catalog_box = HFlowContainer.new()       # category blocks flow side by side, then wrap
	catalog_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(catalog_box)
	_build_catalog()

	var side := VBoxContainer.new()
	_side = side
	GameTheme.set_min(side, (Vector2(300, 0)) / 2.0)
	GameTheme.set_sep(side, 6)
	mid.add_child(side)
	var goods: Array = []          # icons: good_icon(r)
	var stock_box := _side_box(side)
	_stock_box = stock_box
	var stock_head := HBoxContainer.new()      # "Colony stock ........ stored / capacity" on one line (saves a row)
	stock_box.add_child(stock_head)
	_label(stock_head, "Colony stock", 20).add_theme_color_override("font_color", HEADING)
	_cap_label = _label(stock_head, "", 15)
	_cap_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cap_label.modulate = Color(1, 1, 1, 0.8)
	var stock_grid := _res_grid(stock_box)
	_stock_labels.resize(Defs.RES_COUNT)
	for r: int in grid_order():                # every classic resource always listed here (zero = dimmed), see refresh()
		_stock_labels[r] = _res_row(stock_grid, goods, r)
	var pack_panel := _side_box(side)
	_pack_box = pack_panel.get_parent() as Control
	_pack_head = _label(pack_panel, "Pack", 20)
	_pack_head.add_theme_color_override("font_color", HEADING)
	var pack_grid := _res_grid(pack_panel)
	_pack_labels.resize(Defs.RES_COUNT)
	for r: int in grid_order():
		_pack_labels[r] = _res_row(pack_grid, goods, r)

	_make_level_strip(side)

	var bar_row := CenterContainer.new()
	_recent_row = bar_row
	col.add_child(bar_row)
	var bar := PanelContainer.new()
	bar.theme_type_variation = &"SlotBar"
	bar_row.add_child(bar)
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 3)
	bar.add_child(row)
	for i in SLOTS:
		row.add_child(_make_slot(i))
	# small-9: news and the army's card lay on the tiles. The catalog is a list and gives the room by itself; the column
	# beside it shows less of itself while the strip is open.
	NewsRoom.add(panel, mid, [side])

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
	_tip_lock = _label(tv, "", 15)
	_tip_lock.add_theme_color_override("font_color", LOCK_TEXT)
	_tip_lock.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip_lock.visible = false
	_tip_cost = _label(tv, "", 15)
	_tip_cost.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for l: Label in [_tip_lock, _tip_cost]:      # small-9: "Research ... first" on one line made the card wider than the screen
		GameTheme.set_min(l, (Vector2(250, 0)) / 2.0)
	_tip_cit = _label(tv, "", 15)
	_tip_cit.add_theme_color_override("font_color", COST_TEXT)
	_tip_cit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART     # wraps like the description (never widens the tip)
	GameTheme.set_min(_tip_cit, (Vector2(250, 0)) / 2.0)
	_tip_cit.visible = false
	_tip_desc = _label(tv, "", 14)
	_tip_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(_tip_desc, (Vector2(250, 0)) / 2.0)
	root.visible = false
	_apply_locks(null)
	_sync_recent()
	fit_to(Vector2(1280, 720))

func _ready() -> void:
	get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()
	var m = get_parent()                 # v024-simp: main holds a chip's level like a click holds a tile (_on_picked)
	if m != null and m.has_method("set_hand") and picked_level.get_connections().is_empty():
		picked_level.connect(func(id: String, lv: int):
			close()
			m.set_hand(id, true, lv))

func _on_viewport_resized() -> void:
	fit_to(get_viewport().get_visible_rect().size)

## Size the panel to the screen `vp` (minus MARGIN, capped at MAX_ART) so the catalog fills it, and set
## the art-px spacings that the theme scaler doesn't cover. The catalog scrolls (themed bar) when it overflows.
func fit_to(vp: Vector2) -> void:
	var k := GameTheme.scale_for(vp)
	_fit_k = k
	root.offset_bottom = -reserve_art * k        # the menu bar stays visible + clickable below the picker
	var art := (vp / float(k) - Vector2(0, reserve_art) - MARGIN * 2.0).min(MAX_ART).max(Vector2.ZERO)
	panel.custom_minimum_size = Vector2.ZERO if _bare else (art * k).floor()
	var thin := vp.x >= 320.0 and vp.x / float(k) < HEAD_ART
	_head_gap.visible = not thin
	(_hint.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL if thin else Control.SIZE_FILL
	for l: Label in [_hint, more_note, _cit_note]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if thin else TextServer.AUTOWRAP_OFF
	scroll.get_v_scroll_bar().custom_minimum_size.x = SCROLLBAR_W * k
	catalog_box.add_theme_constant_override("h_separation", BLOCK_GAP * k)
	catalog_box.add_theme_constant_override("v_separation", 6 * k)
	for f: HFlowContainer in _flows:
		f.add_theme_constant_override("h_separation", 4 * k)
		f.add_theme_constant_override("v_separation", 4 * k)
	# Catalog width in art px before layout: panel - frame - side column - row gap - scrollbar (the
	# scroll's resized signal repacks with the real width if this guess is off).
	var frame := 0.0
	var sb := panel.get_theme_stylebox(&"panel")
	if sb != null:
		frame = (sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)) / float(k)
	_pack_blocks(art.x - frame - maxf(150.0, _side.get_combined_minimum_size().x / float(k)) - 7 - SCROLLBAR_W, k)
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
	_apply_locks(sim)
	_apply_cit(sim)
	_sync_recent()
	refresh(sim)
	_restate_chips()                     # v024-simp: the level strip's gates as of now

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
	_apply_cit(sim)
	if sim == null:
		return
	if _menu_key(sim) != _tech_n or Contract.mines_in_armoury(sim) != _mines_n:   # research done / mines made while open
		_apply_locks(sim)
		_restate_chips()
	var c = Contract.colony(sim)          # MY colony, read once per refresh
	_no_colony(c == null)
	if c == null:
		_refresh_pack(sim)
		return
	var cit = UiApi.cit(sim)              # lane fix-screens: one stock rule everywhere (the HUD bar's): with citizens on
	if _shown.size() != Defs.RES_COUNT:
		_shown.resize(Defs.RES_COUNT)
	var top := 0
	for r in Defs.RES_COUNT:              # a count is the PUBLIC share (a site takes only that share), families' extra in the tip
		var n0 := int(c.stock[r])
		_shown[r] = clampi(int(cit.public_stock(r)), 0, n0) if cit != null else n0
		if r >= MODERN_FROM and n0 > 0:
			_modern_seen = true
		top = maxi(top, _shown[r])
	var kf: int = K_FROM_BIG if top >= 10000 else 10000   # polish-1210: one style down the column ("9.9k" over "10k", never "9999")
	for r in Defs.RES_COUNT:
		var n := int(c.stock[r])
		var shown := _shown[r]
		_show_amount(_stock_labels[r], r, shown, r < MODERN_FROM or _modern_seen, kf)
		var key := (shown << 32) | n if cit != null else -1
		if _stock_tip_key.size() != Defs.RES_COUNT:
			_stock_tip_key.resize(Defs.RES_COUNT)
			_stock_tip_key.fill(-2)
		if _stock_tip_key[r] == key:          # the tip is rebuilt only when a count changes, never per frame
			continue
		_stock_tip_key[r] = key
		var row := (_stock_labels[r] as Label).get_parent() as Control
		var tip := ""
		if cit != null:
			tip = "%s: %d public, yours to build with" % [String(Defs.RES_NAMES[r]).capitalize(), shown]
			if n > shown:
				tip += "\nFamilies hold %d more: theirs, the government can't use them." % (n - shown)
		elif r >= MODERN_FROM:
			tip = String(Defs.RES_NAMES[r]).capitalize()   # the name may be trimmed in the row
		if row.tooltip_text != tip:
			row.tooltip_text = tip
	var tot := int(c.stock_total())
	var cap := int(c.capacity())
	var kc: int = K_FROM_BIG if maxi(tot, cap) >= 10000 else 10000
	_cap_label.text = "%s / %s" % [short_num(tot, kc), short_num(cap, kc)]
	_refresh_pack(sim)

## Lane space2: no colony of mine = nothing to build from: the picker, the stock and the recent slots go, the pack stays.
func _no_colony(none: bool) -> void:
	if none or _bare:
		NoColony.cover(_stock_box, none, 0, null, [scroll, _hint, more_note, _recent_row, _lv_box.get_parent()])
	if none == _bare:
		return
	_bare = none
	_title.text = "Pack" if none else "Build"
	if is_inside_tree():
		_on_viewport_resized()
	if not none:
		_sync_recent()

var _bare := false

func _refresh_pack(sim) -> void:
	var has := Contract.has_pack(sim)
	_pack_box.visible = has
	if has:
		_pack_head.text = "Pack  %d/%d" % [Contract.pack_total(sim), Contract.pack_limit(sim)]
		var pk := Contract.pack(sim)      # MY pack, read once (Contract.pack_amount reads pid 0)
		for r in Defs.RES_COUNT:
			_show_amount(_pack_labels[r], r, int(pk.get(Defs.RES_IDS[r], 0)))

## Hold `id` (a click or Enter on its tile, or on a recent slot). Locked items can't be picked.
func pick(id: String) -> void:
	if id == "" or is_locked(id) or not tiles.has(id):
		return
	picked.emit(id)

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

func _on_tile_input(ev: InputEvent, id: String) -> void:
	var mb := ev as InputEventMouseButton
	if (mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT) or ev.is_action_pressed("ui_accept"):
		pick(id)
		root.accept_event()

func _on_slot_input(ev: InputEvent, i: int) -> void:
	var mb := ev as InputEventMouseButton
	if (mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT) or ev.is_action_pressed("ui_accept"):
		pick(String(recent[i]))
		root.accept_event()

# --- Internals ---------------------------------------------------------------------------------

func _norm(v) -> Array:
	var out: Array = []
	for i in SLOTS:
		out.append(String(v[i]) if v is Array and i < v.size() and v[i] != null else "")
	return out

func _sync_recent() -> void:
	if slots.size() < SLOTS:
		return
	if _recent_row != null:
		_recent_row.visible = String(recent[0]) != ""
	for i in SLOTS:
		var id := String(recent[i])
		(slots[i] as Control).visible = id != ""
		(_slot_icons[i] as TextureRect).texture = icon(id) if id != "" else null
		var e := Contract.entry(id) if id != "" else {}
		var full := String(e.get("name", id))
		(_slot_names[i] as Label).text = short_label(full)
		(slots[i] as PanelContainer).theme_type_variation = &"SlotSelected" if id != "" and id == hand else &"Slot"
		(slots[i] as Control).tooltip_text = full if short_label(full) != full else ""

## True if catalog item `id` is locked (its tech node isn't researched) as of the last lock update.
func is_locked(id: String) -> bool:
	return _locked.has(id)

static func _tech_count(sim) -> int:
	if sim == null:
		return 0
	var c = Contract.colony(sim)
	if c == null or not ("tech" in c) or c.tech == null:
		return 0
	return int(c.tech.done.size())

## What the lock states depend on: MY colony's tech tree itself and how many nodes are done. The count alone kept the
## last world's locks when another world (or a rejoin) had as many researched nodes, but different ones.
## Signing the town charter opens a stage without a new node, so it counts too (rel-fix), and so does the sandbox.
static func _tech_key(sim) -> int:
	var c = Contract.colony(sim) if sim != null else null
	if c == null or not ("tech" in c) or c.tech == null:
		return 0
	return (int(c.tech.get_instance_id()) * 1021 + _tech_count(sim)) * 4 + int(c.tech.chartered) * 2 + int(c.tech.sandbox)

## What the two build menus show depends on _tech_key and on whether the town may build its own kiln, cement works or
## glassworks today: that opens and closes, and its reason changes, without any research.
static func _menu_key(sim) -> int:
	return _tech_key(sim) * 512 + Contract.works_key(sim)

## Recompute which catalog items are locked and restyle the tiles whose state changed. Runs on open()
## and when the researched count changes (refresh), never per frame.
func _apply_locks(sim) -> void:
	_tech_n = _menu_key(sim) if sim != null else -1
	_mines_n = Contract.mines_in_armoury(sim)
	_apply_modern(sim)
	for id in tiles:
		var txt := Contract.locked_text(sim, id)
		if txt == "":
			txt = Contract.defence_block(sim, id)
		if (txt != "") == _locked.has(id) and String(_locked.get(id, "")) == txt:
			continue
		if txt != "":
			_locked[id] = txt
		else:
			_locked.erase(id)
		var t := tiles[id] as Control
		(_tile_bodies[id] as Control).modulate = LOCKED_TINT if txt != "" else Color.WHITE
		(_lock_marks[id] as Control).visible = txt != ""
		if _lock_whys.has(id):
			for tag: Control in _lock_whys[id]:
				tag.visible = txt != ""
			if Defs.is_town_plant(id):           # researched when it shows: no "Needs Cement", but how it stands
				(_lock_whys[id][0] as Control).visible = false
				(_lock_whys[id][1] as Label).text = Contract.works_tag(sim, id)
		t.mouse_default_cursor_shape = Control.CURSOR_ARROW if txt != "" else Control.CURSOR_POINTING_HAND
	if _hover_id != "" and tiles.has(_hover_id):
		_hover(_hover_id, tiles[_hover_id])

## Citizens on in the shown sim?
func cit_on() -> bool:
	return _cit_on

## Show / hide the citizens note, the chip key and the crest chips when the on/off state of `sim` changes (a bool
## compare otherwise: open() and refresh() call it, never a per-frame walk). The key and chips are made the first time
## citizens are on, so a world without citizens never has them.
func _apply_cit(sim) -> void:
	var on := UiApi.on(sim)
	if on == _cit_on:
		return
	_cit_on = on
	if on and _cit_key == null:
		_make_cit_marks()
	_cit_note.visible = on
	_hint.visible = not on       # two header lines either way: the header keeps its height (test_cit_picker on_fits)
	more_note.text = MORE_NOTE_CIT if on else MORE_NOTE
	if _cit_key != null:
		_cit_key.visible = on
	for id in _cit_tags:
		(_cit_tags[id] as Control).visible = on
	if _hover_id != "" and tiles.has(_hover_id):
		_hover(_hover_id, tiles[_hover_id])

## Lane pub-priv: the key beside the title (brass Public chip + word, crest Family chip + word) and the crest chip in
## the top-left corner of every family-built kind's tile (the lock's corner is the other one).
func _make_cit_marks() -> void:
	var key := HBoxContainer.new()
	key.name = "CitKey"
	GameTheme.set_sep(key, 6)
	key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key.add_child(own_key(true))
	key.add_child(own_key(false))
	_head.add_child(key)
	_head.move_child(key, 1)          # after the title, before the gap
	_cit_key = key
	for id in tiles:
		if not families_build(String(id)):
			continue
		var tag := own_chip(false)
		tag.name = "FamiliesTag"
		tag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		tag.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		(tiles[id] as Control).add_child(tag)
		_cit_tags[id] = tag

## The tooltip line saying who builds `id` under citizens ("" with citizens off).
func cit_tip(id: String) -> String:
	return String(CIT_TIP.get(UiApi.kind_role(id), "")) if _cit_on else ""

func _focus_in_screen() -> Control:
	if not root.is_inside_tree():
		return null
	var f := root.get_viewport().gui_get_focus_owner()
	return f if f != null and root.is_ancestor_of(f) else null

func _first_tile() -> Control:
	for e in Contract.picker_catalog():
		if tiles.has(String(e.id)) and (tiles[String(e.id)] as Control).visible:
			return tiles[String(e.id)]
	return null

## Show the v0.2.1 workshop tiles whose era has come (Contract.modern_shown) and, if any changed, re-measure the
## blocks and repack them. Runs from _apply_locks (open and research changes), never per frame.
func _apply_modern(sim) -> void:
	var changed := false
	for id in _modern:
		var on := Contract.modern_shown(sim, String(id))
		var t := tiles[id] as Control
		if t.visible != on:
			t.visible = on
			changed = true
	if not changed:
		return
	for b in _blocks:
		var ws: Array = []
		for id in b.ids:
			if (tiles[id] as Control).visible:
				ws.append(tile_width(String(b.names[id]), String(id)))
		b["w"] = ws
		(b.block as Control).visible = not ws.is_empty()
	_packed_w = -1.0
	if _last_cw > 0.0:
		_pack_blocks(_last_cw, _packed_k if _packed_k > 0 else maxi(1, GameTheme.ui_scale))

func _build_catalog() -> void:
	var cats: Array = []
	var by_cat := {}
	for e in Contract.picker_catalog():
		if bool(e.get("bridge", false)):
			continue    # v0.2.2: the bridges live in the Build dock (the hammer) only; an 8th block here breaks the unscrolled fit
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
			w += tile_width(String(by_cat[c][j].get("name", by_cat[c][j].id)), String(by_cat[c][j].id))
		GameTheme.set_min(flow, Vector2(w + (n - 1) * 4, 0))
		block.add_child(flow)
		var ws: Array = []
		var ids: Array = []
		var names := {}
		for e in by_cat[c]:
			var id := String(e.id)
			ids.append(id)
			names[id] = String(e.get("name", id))
			if Defs.is_modern_kind(id) or Defs.is_town_plant(id):
				_modern[id] = true           # hidden until its era (_apply_modern): not in the packing widths either
			else:
				ws.append(tile_width(names[id], id))
		block.visible = not ws.is_empty()
		_blocks.append({"flow": flow, "w": ws, "ids": ids, "names": names, "block": block})
		for e in by_cat[c]:
			var t := _make_tile(e)
			t.visible = not _modern.has(String(e.id))
			flow.add_child(t)

func _on_scroll_resized() -> void:
	var k := float(maxi(1, _fit_k if _fit_k > 0 else GameTheme.ui_scale))   # not ui_scale: main may update it later in a resize
	_pack_blocks((scroll.size.x - scroll.get_v_scroll_bar().custom_minimum_size.x) / k, int(k))

## Shape the category blocks for a catalog `cw` art px wide: each block picks how many tiles a row holds
## (all, 5 or half; never one per row) so the blocks, flowing like the HFlowContainer does, stack as short
## as possible (ties: fewest tile rows, i.e. the natural shapes). Depends on the width only, so the
## estimate in fit_to and the real size (scroll resized) agree. Cached by width and scale.
func _pack_blocks(cw: float, k: int) -> void:
	cw = floorf(cw)
	if cw > 0.0:
		_last_cw = cw
	if cw <= 0.0 or (cw == _packed_w and k == _packed_k) or _blocks.is_empty():
		return
	_packed_w = cw
	_packed_k = k
	var opts: Array = []                       # per block: Array of [width, rows]
	for b in _blocks:
		var ws: Array = b.w
		var n := ws.size()
		var o: Array = []
		if n == 0:                             # every tile hidden (not its era yet): the block is hidden, takes no room
			opts.append([[0.0, 0]])
			continue
		var seen := {}
		var narrow := INF
		for cap in [n, mini(n, 5), maxi(2, ceili(n / 2.0))]:
			var w := _tight_width(ws, _cap_width(ws, cap))
			narrow = minf(narrow, w)
			if seen.has(w) or w > cw:          # wider than the catalog would force the panel wider
				continue
			seen[w] = true
			o.append([w, _flow_rows(ws, w)])
		if o.is_empty():                       # tiny screen: the narrowest shape (it may still overflow)
			# nits-3: Defence alone was 778 px across at 1024x768 and pushed the stock column off the window
			for cap in range(mini(mini(n, 5), maxi(2, ceili(n / 2.0))) - 1, 0, -1):
				if narrow <= cw:
					break
				narrow = minf(narrow, _tight_width(ws, _cap_width(ws, cap)))
			o.append([narrow, _flow_rows(ws, narrow)])
		opts.append(o)
	var pick: Array = []
	pick.resize(_blocks.size())
	pick.fill(0)
	var best: Array = pick.duplicate()
	var best_h := INF
	var best_r := 1 << 30
	while true:
		var h := 0.0
		var x := -1.0
		var line_r := 0
		var rows := 0
		for i in _blocks.size():
			if (_blocks[i].w as Array).is_empty():
				continue
			var o: Array = opts[i][pick[i]]
			rows += int(o[1])
			if x >= 0.0 and x + BLOCK_GAP + float(o[0]) <= cw:
				x += BLOCK_GAP + float(o[0])
				line_r = maxi(line_r, int(o[1]))
			else:
				if x >= 0.0:
					h += _block_h(line_r) + 6
				x = float(o[0])
				line_r = int(o[1])
		h += _block_h(line_r)
		if h < best_h - 0.5 or (absf(h - best_h) <= 0.5 and rows < best_r):
			best_h = h
			best_r = rows
			best = pick.duplicate()
		var j := 0                              # next combination (odometer)
		while j < pick.size():
			pick[j] += 1
			if pick[j] < (opts[j] as Array).size():
				break
			pick[j] = 0
			j += 1
		if j == pick.size():
			break
	for i in _blocks.size():
		var w: float = opts[i][best[i]][0]
		var f: Control = _blocks[i].flow
		f.set_meta(&"gt_min", Vector2(w, 0))
		f.custom_minimum_size = Vector2(w * k, 0)

## Width (art px) of a tile flow holding at most `cap` tiles a row: its widest row of consecutive tiles.
static func _cap_width(ws: Array, cap: int) -> float:
	var w := 0.0
	var i := 0
	while i < ws.size():
		var row := 0.0
		for j in range(i, mini(i + cap, ws.size())):
			row += float(ws[j]) + (4.0 if j > i else 0.0)
		w = maxf(w, row)
		i += cap
	return w

## The narrowest flow that puts tiles `ws` in no more rows than one `w` wide does. Lane nits-2: rows filled from the
## front leave a short last row, so Power (3 tiles) took 162 where 140 does; beside the wider locked Industry tiles it
## no longer fitted, went to a line of its own and fell below the fold.
static func _tight_width(ws: Array, w: float) -> float:
	var rows := _flow_rows(ws, w)
	var widest := 0.0
	for x in ws:
		widest = maxf(widest, float(x))
	var best := w
	for i in ws.size():
		var run := -4.0
		for j in range(i, ws.size()):          # the answer is as wide as one of its rows: a run of tiles
			run += 4.0 + float(ws[j])
			if run >= best:
				break
			if run >= widest and _flow_rows(ws, run) <= rows:
				best = run
	return best

## Rows the HFlowContainer makes for tiles `ws` in a flow `w` wide (greedy, like the container).
static func _flow_rows(ws: Array, w: float) -> int:
	var rows := 1
	var x := -1.0
	for t in ws:
		if x < 0.0:
			x = float(t)
		elif x + 4 + float(t) <= w + 0.01:
			x += 4 + float(t)
		else:
			rows += 1
			x = float(t)
	return rows

## Height (art px) of a line of category blocks whose tallest holds `rows` tile rows (heading 9 + gap 2).
static func _block_h(rows: int) -> float:
	return 11.0 + rows * TILE.y / 2.0 + (rows - 1) * 4.0

func _make_tile(e: Dictionary) -> Control:
	var id := String(e.id)
	var t := PanelContainer.new()
	t.name = "Tile_" + id
	t.theme_type_variation = &"Slot"
	GameTheme.set_min(t, Vector2(tile_width(String(e.get("name", id)), id), TILE.y / 2.0))
	t.focus_mode = Control.FOCUS_ALL
	t.mouse_filter = Control.MOUSE_FILTER_STOP
	t.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.add_child(v)
	_tile_bodies[id] = v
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
	var lock := TextureRect.new()        # top-right corner of the tile (the panel fits it by its size flags)
	lock.name = "Lock"
	lock.texture = lock_icon()
	lock.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	lock.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	lock.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GameTheme.set_min(lock, Vector2(11, 12))
	lock.size_flags_horizontal = Control.SIZE_SHRINK_END
	lock.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lock.visible = false
	t.add_child(lock)
	_lock_marks[id] = lock
	var why_txt := lock_word(id)            # lane fix-screens: a locked tile says what unlocks it without a hover (QA 12-10:
	if why_txt != "":                       # padlock + dim only). Over the lower half of the dimmed icon, outside the dimmed
		# body so it stays full colour; the full "Research X first" stays on hover.
		# lane nits-1224 (look-1223 #22): "Civics" alone over "Town Hall" read as a second name of the building, so
		# "Needs" stands in front of it, on the padlock's line in the tile's other corner.
		# A family-built kind has its crest in that corner: there it stands between the crest and the padlock.
		var needs := _lock_tag(t, "LockNeeds", NEEDS)
		if not families_build(id):
			needs.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		needs.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_lock_whys[id] = [needs, _lock_tag(t, "LockWhy", why_txt)]
	t.gui_input.connect(_on_tile_input.bind(id))
	t.mouse_entered.connect(_hover.bind(id, t))
	t.focus_entered.connect(_hover.bind(id, t))
	t.mouse_exited.connect(_unhover.bind(id))
	t.focus_exited.connect(_unhover.bind(id))
	tiles[id] = t
	return t

## One red tag of a locked tile, in the tile's middle (hidden until the tile is locked).
static func _lock_tag(tile: Control, node_name: String, text: String) -> Label:
	var l := Label.new()
	l.name = node_name
	l.text = text
	GameTheme.set_font(l, 1)
	l.add_theme_color_override("font_color", LOCK_TEXT)
	l.add_theme_stylebox_override("normal", _why_box())
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.visible = false
	tile.add_child(l)
	return l

## The tags' backing (shared): cream, so the red name reads over the dimmed icon.
static var _why_sb: StyleBoxFlat = null
static func _why_box() -> StyleBoxFlat:
	if _why_sb == null:
		_why_sb = StyleBoxFlat.new()
		_why_sb.bg_color = Color("#f4e6c4")
		_why_sb.content_margin_left = 2
		_why_sb.content_margin_right = 2
	return _why_sb

## Width a Label really takes for `text` in art px at the 1x font (each glyph advances its width + 1).
static func label_width(text: String) -> int:
	return PixelFont.text_width(text) + 1

## Catalog tile width in art px: TILE, or wider so the whole name shows (Slot frame 4 + 2 px air each side; lane
## fix-screens: was 1, the names touched the frame at 2560) and, for a kind research unlocks, its tech's name too
## (the "LockWhy" tag on a locked tile, 1 px of tag on each side) and, on a family-built one, crest + "Needs" + padlock
## side by side (nits-1224): the width never changes when the lock does.
const NEEDS := "Needs"
static func tile_width(name: String, id: String = "") -> float:
	var w := maxf(TILE.x / 2.0, label_width(name) + 11)
	var why := lock_word(id)
	if why == "":
		return w
	if families_build(id):
		w = maxf(w, label_width(NEEDS) + 2 + 2 * (OwnMarks.CHIP_SIZE.x + 1) + 8)
	return maxf(w, label_width(why) + 13)

## The tech that unlocks catalog item `id` ("Mining"; "" = never locked): the short reason on a locked tile.
static func lock_word(id: String) -> String:
	if id == "":
		return ""
	var n := Contract.unlock_node(null, id)
	return "" if n == "" else Contract.tech_name(n)

## A recent-slot label that fits `max_w` art px: the name, else its first word, else that word cut + ".".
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
	var nm := _label(stack, "", 11)
	nm.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	nm.offset_top = -9 * k; nm.offset_bottom = k
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.clip_text = true
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.gui_input.connect(_on_slot_input.bind(i))
	_slot_icons.append(ic)
	_slot_names.append(nm)
	slots.append(s)
	return s

func _hover(id: String, t: Control) -> void:
	_hover_id = id
	show_levels(id)
	for k in tiles:
		(tiles[k] as PanelContainer).theme_type_variation = &"SlotSelected" if k == id else &"Slot"
	var e := Contract.entry(id)
	_tip_name.text = String(e.get("name", id))
	_tip_lock.text = String(_locked.get(id, ""))
	_tip_lock.visible = _tip_lock.text != ""
	_tip_cost.text = "Cost: " + cost_text(Contract.price(_sim, id, e.get("cost", [])))
	var sz = e.get("size", null)
	var size_txt := ""
	if bool(e.get("road", false)) or bool(e.get("per_tile", false)):   # v0.2.2: a bridge's price is per deck tile
		size_txt = " a tile"
	elif sz is Vector2i:
		size_txt = SEP + "%dx%d tiles" % [sz.x, sz.y]
	_tip_cost.text += size_txt
	_tip_cit.text = cit_tip(id)
	_tip_cit.visible = _tip_cit.text != ""
	if _tip_cit.visible:                 # lane pub-priv: in the owner's colour (crest red: families build it, brass: public)
		_tip_cit.add_theme_color_override("font_color", OwnMarks.FAMILY_TEXT if families_build(id) else OwnMarks.PUBLIC_TEXT)
	_tip_desc.text = Charter.desc(id, String(e.get("desc", "")), _cit_on)   # lane th-text: no "sign" with citizens
	_tip_desc.visible = _tip_desc.text != ""
	tip.visible = true
	_fit_tip()
	var r := t.get_global_rect()
	var ms := tip.get_combined_minimum_size()
	var vp := root.get_viewport_rect().size if root.is_inside_tree() else Vector2(1280, 720)
	var g := GameTheme.px(4)
	var p := Vector2(r.end.x + g, r.position.y)
	if p.x + ms.x > vp.x - g:
		p.x = r.position.x - ms.x - g
	if p.x < g:                          # a phone: no room beside the tile, so above it, or below
		p.x = clampf(r.position.x, g, maxf(g, vp.x - ms.x - g))
		p.y = r.position.y - ms.y - g
		if p.y < g and vp.y - r.end.y > r.position.y:
			p.y = r.end.y + g
	p.y = clampf(p.y, g, maxf(g, vp.y - ms.y - g))
	tip.position = p

## The hover card's words at its own width, and its size. A wrapping label counts its lines at the width it has now:
## at first that was one word wide, and the card kept the height of that.
func _fit_tip() -> void:
	for l: Label in [_tip_lock, _tip_cost, _tip_cit, _tip_desc]:
		l.update_minimum_size()
	tip.reset_size()

func _unhover(id: String) -> void:
	if tiles.has(id) and not (tiles[id] as Control).has_focus():
		(tiles[id] as PanelContainer).theme_type_variation = &"Slot"
	if _hover_id == id:
		_hover_id = ""
		tip.visible = false

# --- v024-simp: the "Build as level:" strip (the Build dock's words and chips) -----------------------------------------
## The side column's last box: the building last pointed at (hover or keyboard focus) and, when it has levels, one chip
## per level (the dock's: the number, "Level N: name" tip; a gated level greyed and says why). A chip holds that
## building at that level and closes the picker, as a click on its tile does; a click on the tile itself holds the
## level picked last for it (main.set_hand's memory).
const LEVEL_HEAD := "Build as level:"
const LEVEL_NONE := "Point at a building"
const LEVEL_ONE := "%s: one level"
const LEVEL_W := 140                 # art px a strip line may use (the side column is 150)
var _lv_box: VBoxContainer
var _lv_name: Label
var _lv_flow: HFlowContainer
var _lv_group := ""                  # the group the chips show ("" = none)
var lv_chips: Array = []             # [[chip Button, kind, level], ...] of the strip shown (tests / QA)

func _make_level_strip(side: Control) -> void:
	_lv_box = _side_box(side)
	(_lv_box.get_parent() as Control).name = "LevelStrip"
	var head := _label(_lv_box, LEVEL_HEAD, 20)
	head.add_theme_color_override("font_color", HEADING)
	_lv_name = _label(_lv_box, LEVEL_NONE, 15)
	_lv_name.name = "LevelName"
	_lv_flow = HFlowContainer.new()
	_lv_flow.name = "LevelChips"
	_lv_box.add_child(_lv_flow)

## Every level `id` can be placed at, lowest first, as [kind, lv] (the Build dock's level_chips for its group): a
## family (homes, storage) = its kinds at their base levels then the top kind's higher levels; any other leveled kind
## = its own levels; [] = one level only.
static func level_pairs(id: String) -> Array:
	var out: Array = []
	if not Levels.has_levels(id):
		return out
	var fam := Levels.family(id)
	if Levels.FAMILY_KIND.has(fam):
		var ks: Array = Levels.FAMILY_KIND[fam]
		for i in ks.size():
			if String(ks[i]) != "":
				out.append([String(ks[i]), i])
		var top := String(ks.back())
		for l in range(Levels.base_level(top) + 1, Levels.max_level(top) + 1):
			out.append([top, l])
	else:
		for l in range(Levels.base_level(id), Levels.max_level(id) + 1):
			out.append([id, l])
	return out if out.size() >= 2 else []

## Why kind at level l can't be placed yet ("" = it can): its research, else (above its base) the level's gate.
func level_lock(kind: String, l: int) -> String:
	if not Contract.has_colony(_sim):
		return ""
	var why := Contract.locked_text(_sim, kind)
	if why == "" and l != Levels.base_level(kind):
		why = Levels.place_level_error(Contract.colony(_sim), kind, l)
		if why != "":
			why = why[0].to_upper() + why.substr(1)
	return why

## The strip shows building `id` (its group's chips are made again only when the group changes).
func show_levels(id: String) -> void:
	if _lv_box == null or id == "":
		return
	var pairs := level_pairs(id)
	var nm := String(Contract.entry(id).get("name", id))
	var group := Levels.family(id) if not pairs.is_empty() else ""
	if pairs.is_empty():
		nm = LEVEL_ONE % nm
	elif Levels.FAMILY_KIND.has(group):
		nm = group.capitalize()          # one strip for the family: "Homes" (Shelter L0 .. Stone house L7), "Storage"
	_lv_name.text = fit_lines(nm, LEVEL_W)
	if group == _lv_group and group != "":
		_restate_chips()
		return
	_lv_group = group
	for ch in lv_chips:
		(ch[0] as Node).queue_free()
	lv_chips.clear()
	for pr in pairs:
		var b := Button.new()
		b.name = "Lv%d" % int(pr[1])
		b.text = str(int(pr[1]))
		b.focus_mode = Control.FOCUS_NONE
		GameTheme.set_font(b, 1)
		b.pressed.connect(_level_chip.bind(String(pr[0]), int(pr[1])))
		_lv_flow.add_child(b)
		lv_chips.append([b, String(pr[0]), int(pr[1])])
	_restate_chips()

func _restate_chips() -> void:
	var c = Contract.colony(_sim) if _sim != null else null
	for ch in lv_chips:
		var b := ch[0] as Button
		b.visible = int(ch[2]) <= Contract.top_here(c, String(ch[1]), Levels.base_level(String(ch[1])))
		var why := level_lock(String(ch[1]), int(ch[2]))
		var nm := Levels.level_name(String(ch[1]), int(ch[2]))
		if nm == "":
			nm = String(Defs.bdef(String(ch[1])).get("name", ch[1]))
		b.tooltip_text = "Level %d: %s" % [int(ch[2]), nm] + ("\n" + why if why != "" else "")
		b.disabled = why != ""

func _level_chip(kind: String, l: int) -> void:
	if level_lock(kind, l) != "":
		return
	picked_level.emit(kind, -1 if l == Levels.base_level(kind) else l)

## text broken at spaces into lines of at most w art px (the pixel font; autowrap stays off).
static func fit_lines(text: String, w: int) -> String:
	var out: Array = []
	var cur := ""
	for word in text.split(" "):
		var t := word if cur == "" else cur + " " + word
		if cur != "" and PixelFont.text_width(t) > w:
			out.append(cur)
			cur = word
		else:
			cur = t
	if cur != "":
		out.append(cur)
	return "\n".join(out)

func _side_box(parent: Control) -> VBoxContainer:
	var box := PanelContainer.new()
	box.theme_type_variation = &"ResourceBar"
	parent.add_child(box)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 3)
	box.add_child(v)
	return v

const MODERN_FROM := 15   # v0.2.1: Res SALTPETER..ENGINE: hidden in both columns until held (the 15 classic goods keep their layout)
## v0.2.1: grid order of the modern goods after the 15 classic ones (two per row, the 15 classic ones end on a left
## cell): Steel fills the right cell beside Parts, then the long names (Saltpeter, Gunpowder, Explosive) sit in the
## left column (as wide as Cut Stone) and the short ones (Oil, Fuel, Engine) in the right one, so the side column
## keeps its 15-good width (the catalog beside it keeps every group above the fold). They show together (stock).
const MODERN_ORDER := [16, 15, 17, 19, 18, 20, 21]

## Child order of the stock / pack grids: the classic goods, then MODERN_ORDER (any good not in it at the end).
static func grid_order() -> Array:
	var out: Array = []
	for r in mini(MODERN_FROM, Defs.RES_COUNT):
		out.append(r)
	for r: int in MODERN_ORDER:
		if r < Defs.RES_COUNT:
			out.append(r)
	for r in range(MODERN_FROM, Defs.RES_COUNT):
		if not out.has(r):
			out.append(r)
	return out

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
## classic resource always shows, zero dimmed, so the box lists the whole economy; a modern good (MODERN_FROM..)
## joins (all 7 at once) once the colony has held any (refresh passes `all` for them from then on).
func _show_amount(l: Label, r: int, n: int, all: bool = false, k_from: int = 10000) -> void:
	l.text = short_num(n, k_from)
	var row := l.get_parent() as Control
	row.visible = all or n > 0 or r < 4
	row.modulate.a = 0.5 if all and n == 0 else 1.0

## A count in at most 4 characters (9999, 10k, 999k, 1.2M, 12M): the stock column keeps the width it has with
## 4-digit stock, so a sandbox's 5- and 6-digit stock doesn't squeeze the catalog and push a group below the
## fold (QA V-3). Exact numbers: the Storage screen and the Overview.
## k_from (polish-1210): where the k style starts. A column whose biggest number is 10k or more passes K_FROM_BIG,
## so 1000..9999 read "1.0k".."9.9k" next to "10k" instead of a bare "9999" (rounded down, like the rest).
static func short_num(n: int, k_from: int = 10000) -> String:
	if n < k_from:
		return str(n)
	if n < 10000:
		return "%d.%dk" % [n / 1000, (n / 100) % 10]
	if n < 1000000:
		return "%dk" % (n / 1000)
	if n < 10000000:
		return "%d.%dM" % [n / 1000000, (n / 100000) % 10]
	return "%dM" % (n / 1000000)

func _res_row(parent: Control, goods: Array, r: int) -> Label:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 3)
	GameTheme.set_min(h, (Vector2(134, 0)) / 2.0)
	h.visible = r < MODERN_FROM             # modern goods: shown by refresh once held
	parent.add_child(h)
	var ic := TextureRect.new()
	ic.texture = good_icon(r)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	GameTheme.set_min(ic, (Vector2(22, 22)) / 2.0)
	h.add_child(ic)
	var nm := _label(h, String(Defs.RES_NAMES[r]).capitalize(), 15)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if r >= MODERN_FROM:                    # v0.2.1: never widens its column ("Gunpowder" is a hair wider than "Cut Stone"):
		nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS   # trimmed to the cell, full name in the row tip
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

## v0.2.4 wire: a leveled kind's icon at level lv (doc 3.9): that level's own sprite (LevelsLadder.sprite_name of its
## look), else the highest ready level below it (game/art/levels_atlas.gd resolve asks for the missing one), so a
## level above the base never shows the L1 icon once any higher sprite is ready. lv < 0 or the kind's base = icon(id).
## Not cached until the wanted sprite is ready (it is drawn lazily).
static func level_icon(id: String, lv: int) -> Texture2D:
	if lv < 0 or not Levels.has_levels(id) or lv == Levels.base_level(id):
		return icon(id)
	var key := "%s@%d" % [id, lv]
	if _icons.has(key):
		return _icons[key]
	var s = Art.get_set()
	if s == null:
		return icon(id)
	var want := LevelsLadder.sprite_name(Levels.look({"kind": id, "lv": lv}), id)
	var name := want
	if not s.has(want) and s.get("levels") != null:
		name = s.levels.resolve(Levels.family(id), lv, id)
	if not s.has(name):
		return icon(id)
	var tex: Texture2D = s.tex(name)
	if name == want:
		_icons[key] = tex
	return tex

## The building's icon (cached): the ArtSet's `icon/<kind>` (16x16 UI icon), else its
## `building/<kind>` sprite, else a placeholder (kinds the art lane hasn't drawn yet).
static func icon(id: String) -> Texture2D:
	if _icons.has(id):
		return _icons[id]
	var tex: Texture2D = art_tex("icon/" + id)
	if tex == null and id == Contract.ROAD:
		tex = ImageTexture.create_from_image(road_image())
	if tex == null:
		tex = art_tex("building/" + id)
		if tex != null and Levels.has_levels(id):       # a kind whose own level has level art: that, once it is drawn
			var want := LevelsLadder.sprite_name(Levels.look({"kind": id, "lv": Levels.base_level(id)}), id)
			var s = Art.get_set()
			if want.begins_with("lv/"):
				if not s.has(want):                     # not kept: asked before the level art exists, it would stay for good
					if s.get("levels") != null:
						s.levels.request(want)
					return tex
				tex = s.tex(want)
	if tex == null and Defs.is_town_plant(id) and Art.get_set() != null:   # its only picture is its level 1 art: drawn once, here
		var im: Image = LevelsLadder.image_for(LevelsLadder.sprite_name(Levels.look({"kind": id, "lv": 1}), id))
		if im != null:
			tex = ImageTexture.create_from_image(im)
	if tex == null:
		var w := 2
		var h := 2
		var e := Contract.entry(id)
		var sz = e.get("size", null)
		if sz is Vector2i:
			w = sz.x; h = sz.y
		elif Defs.has_kind(id):
			w = Defs.bdef(id).size.x; h = Defs.bdef(id).size.y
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

## The road tool's 16x16 icon (no ArtSet sprite): a patch of staggered cobbles, lit from the top-left,
## INK_SOFT mortar, one INK outline (same rules as game/art/recipes/icons.gd).
static func road_image() -> Image:
	var im := Px.img(16, 16)
	Px.rect(im, 2, 3, 12, 11, P.STONE[0])            # mortar bed
	for row in 4:
		var y := 3 + row * 3
		var h := mini(2, 14 - y)
		var x := 2 - (row % 2) * 2                    # odd rows start half a stone left (staggered)
		while x < 14:
			var x0 := maxi(x, 2)
			var x1 := mini(x + 3, 14)                 # stone = 3 px wide + 1 px mortar
			if x1 - x0 >= 1:
				Px.rect(im, x0, y, x1 - x0, h, P.STONE[2])
				Px.rect(im, x0, y, x1 - x0, 1, P.STONE[3])    # lit top edge
				Px.put(im, x0, y, P.STONE[4])                  # top-left glint
				if h > 1:
					Px.put(im, x1 - 1, y + h - 1, P.STONE[1])  # shaded bottom-right
			x += 4
	for c in [Vector2i(2, 3), Vector2i(13, 3), Vector2i(2, 13), Vector2i(13, 13)]:
		im.set_pixel(c.x, c.y, Color(0, 0, 0, 0))    # rounded corners
	Px.outline(im, P.INK)
	return im

## The lock mark on a locked catalog tile (11x12, cached): a brass padlock with a metal shackle.
static func lock_icon() -> Texture2D:
	if _lock_tex != null:
		return _lock_tex
	var im := Px.img(11, 12)
	Px.rect(im, 3, 2, 1, 4, P.METAL[3])               # shackle
	Px.rect(im, 7, 2, 1, 4, P.METAL[2])
	Px.rect(im, 4, 1, 3, 1, P.METAL[3])
	Px.rect(im, 2, 5, 7, 5, P.BRASS[2])               # body
	Px.rect(im, 2, 5, 7, 1, P.BRASS[3])
	Px.rect(im, 2, 9, 7, 1, P.BRASS[1])
	Px.put(im, 5, 6, P.INK)                           # keyhole
	Px.put(im, 5, 7, P.INK)
	Px.outline(im, P.INK)
	_lock_tex = ImageTexture.create_from_image(im)
	return _lock_tex

## Lane pub-priv: true for the kinds families build themselves (UiApi.kind_role "private", or "dual": families build
## them too). These get the crest Family chip in the pickers; whatever the player places is public either way.
static func families_build(id: String) -> bool:
	return UiApi.kind_role(id) != "public"

## An ownership chip (own_marks.gd, CHIP_SIZE art px, nearest): the brass Public banner or the generic crest Family
## pennant. Never takes the mouse.
static func own_chip(public: bool) -> TextureRect:
	var c := TextureRect.new()
	c.texture = OwnMarks.public_chip() if public else OwnMarks.family_chip(0)
	c.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GameTheme.set_min(c, Vector2(OwnMarks.CHIP_SIZE))
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c

## A chip and a word beside it in the owner's colour on parchment: "Public" (brass) or "Family" (crest red), or
## `text` instead of the word. 1x font, the chip's height (13 art px).
static func own_key(public: bool, text := "") -> HBoxContainer:
	var h := HBoxContainer.new()
	h.name = "PublicKey" if public else "FamilyKey"
	GameTheme.set_sep(h, 2)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(own_chip(public))
	var l := Label.new()
	l.name = "Word"
	l.text = text if text != "" else (OwnMarks.PUBLIC_WORD if public else OwnMarks.FAMILY_WORD)
	GameTheme.set_font(l, 1)
	l.add_theme_color_override("font_color", OwnMarks.PUBLIC_TEXT if public else OwnMarks.FAMILY_TEXT)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(l)
	return h
