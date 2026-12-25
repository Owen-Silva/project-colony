extends VBoxContainer
## The menu bar (lane menubar, 2026-12-05): the 9-slot bar at the bottom centre. It used to hold buildings; now
## keys 1-9 / clicks open the game's menus (Owen 12-05, fixed order in ui/menu_registry.gd): 1 Build, 2 Command
## mode, 3 Map, 4 People, 5 Tech, 6 Economy (Government in a citizens world: ui/cit_ui.gd swaps the slot; Y opens the
## Economy window there), 7 Trade, 8 Army, 9 More. Look = our own parchment/brass theme
## (SlotBar tray, Slot / SlotSelected wells; icons drawn in code by game/art/menu_icons.gd), key digit in each
## slot's corner, name (+ what unlocks it) on hover. The open menu's slot wears the brass SlotSelected frame;
## a locked slot is dimmed with a small padlock and never opens (a press shows its hint above the slot).
##
## Column, bottom to top: the bar, the name of the building in hand (fades after NAME_SHOW_S).
## The off-hand slot (lane qol 12-08, was the 9-building recent strip; Owen: "only one thing at a time similar to
## minecrafts off hand"): the building held before, shown while it holds one, "F" in its corner; a click, F or the
## wheel swap it with the hand (main.swap_hand). It is NOT in the column (lane hudfix2, 12-05):
## stacked above the health / pack row it covered the tiles 4-6 below the hero at 720p, zoom 1. It is a block of
## up to RECENT_COLS x 2 wells on the bar's row, left of it (place_recent); its owner (ColonyHud) parents it.
## Two live (uncached) popups go on their own layer under `popup_parent` (over every HUD card): the More popup
## (Options / Save / Controls / Console / Overview, above slot 9) and the locked-hint bubble.
##
## Perf: this column sits in ColonyHud's draw cache (ColonyHud._hotbar_col): it only re-renders when a control
## here changes. Per frame: one open-slot poll (<= 9 bool callables, no allocation) and the name fade; locks,
## tooltips and recent dimming change only from refresh_locks() (main's 4 Hz HUD refresh) and only on a change.

signal slot_pressed(index: int)          # left click on menu slot `index` (main: menus.press)
signal recent_pressed(kind: String)      # left click on a building in the recent strip (main: hold it)
signal more_pressed(action: String)      # a More row: "options", "save", "help", "console", "overview"

const MenuIcons = preload("res://game/art/menu_icons.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")

const SLOTS := 9
const RECENT_MAX := 1                    # lane qol: one off-hand slot
const LOCKED_ALPHA := 0.4                # a locked menu / a recent building that still needs research
const NAME_SHOW_S := 2.0                 # the hand's name fades after this long
const HINT_S := 2.5                      # a locked slot's hint bubble stays this long after a press
const FLASH_S := 1.2                     # an opened menu's name flashes over its slot this long
## look-lk5b #6: what each slot's screen does, one short true line under "Name  (key)" in its tooltip (read off each
## screen's real tabs and tools). PEOPLE_CIT / GOV: the citizens world's People and Government screens (ui/cit_ui.gd).
const TIPS := {"build": "Pick a building and place it from above",
	"command": "Free camera: mark areas to chop, mine, gather or clear",
	"map": "The explored world, your buildings and your people",
	"people": "Your people, stock, food and buildings",
	"tech": "The research tree: pick what to learn next",
	"economy": "Prices, freight, taxes, contracts and businesses",
	"trade": "Trade with the civilizations you have met",
	"army": "Recruit soldiers; squads, raids, defences and arms",
	"more": "Options, save, controls, the helper and the console"}
const TIP_PEOPLE_CIT := "Every family: what it is doing and why"
const TIP_GOV := "Laws, works crew, petitions and the stockpile"
const MORE_ITEMS := [["options", "Options"], ["save", "Save"], ["help", "Controls"], ["helper", "Ask the helper  (F4)"],
	["console", "Console  (T)"], ["overview", "Overview"]]   # Colony overview. Tab = slot 4 in single player only.
	# v021-simp-names: "helper" opens the helper as F4 does (ui/helper/helper_panel.gd listens).
## Art px kept free at the bottom of the screen for the bar (bottom margin 4 + bar 26 + gap 4): full screens
## that should leave the bar usable fit above it (fit_above).
const RESERVE_ART := 34
## The recent strip: wells per row (9 = 5 + 4), and its right edge in art px left of the screen centre: clear of
## the bar (~117 art px each side of the centre) and of the health bar above the bar's row (survival_hud: 131 ..
## 6 art px left of the centre, 58 .. 76 art px above the bottom; the 2-row strip is 63 tall). Left end at most
## 135 + 134 = 269 art px from the centre: on screen down to the 640-art-px-wide canvas (720p / 1080p).
const RECENT_COLS := 1
const RECENT_RIGHT_ART := 135

var registry                             # ui/menu_registry.gd
var popup_parent: Control                # where the More popup and the hint bubble live (the HUD root)
var on_modulate: Callable                # called when a modulate changes (no redraw signal: the cache owner re-renders)
var item_name: Label
var recent_box: PanelContainer          # the recent strip (not a child of the column: the owner places it)
var bar: PanelContainer
var slots: Array = []                    # PanelContainer per menu slot
var _icons: Array = []
var _keys: Array = []
var _locks: Array = []
var _recent_slots: Array = []
var _recent_icons: Array = []
var more: PanelContainer                 # the More popup
var more_buttons := {}                   # action -> Button
var hint_box: PanelContainer
var hint_clear: Callable                # -> screen rects the hint bubble stays above: Health and Pack (main)
var hint_label: Label
## QA 12-10: the hint bubble sat on the HUD's layer (5), under GovPanel and the other full screens (8), so a
## locked press with a screen open showed a sliver ("Hrmy"). It lives on its own layer above them (below pause, 10);
## a CanvasLayer breaks theme inheritance, so its root borrows the HUD's theme each time the bubble shows.
const HINT_LAYER := 9
var _hint_layer: CanvasLayer
var _hint_root: Control
var _hint_t := 0.0
var _hint_slot := -1
var _open := -2                          # slot drawn as open (-1 none; -2 = not synced yet)
var _locked: Array = []                  # per slot, as drawn
var _tips: Array = []                    # per slot tooltip, as set
var recent: Array = []                   # building ids shown in the strip
var _sim = null                          # the last sim refresh_locks saw: an outpost's price is the town's (stone-dry)
var _op_price := ""
var hand_lv := -1                        # the level it is held at (-1 = its first)
var recent_lv := -1                      # the off-hand's level
var hand := ""                           # the building in hand ("" = empty hand)
var _name_t := 0.0
var _recent_tech := -1                   # Inventory._tech_key the recent dimming was computed for
var _recent_dimmed: Array = []           # the strip it was computed for

static var _lock_tex: Texture2D

func _init() -> void:
	name = "MenuBar"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_END
	GameTheme.set_sep(self, 2)
	item_name = Label.new()
	GameTheme.set_font(item_name, 1)
	item_name.theme_type_variation = &"HudLabel"
	item_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	item_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item_name.visible = false
	add_child(item_name)
	recent_box = _tray(RECENT_COLS)
	recent_box.name = "RecentStrip"
	recent_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	recent_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var rrow := recent_box.get_child(0)
	for i in RECENT_MAX:
		var s := _well(rrow)
		s.gui_input.connect(_on_recent_input.bind(i))
		_recent_slots.append(s)
		_recent_icons.append(_icon(s))
		var fk := Label.new()                      # lane qol: the swap key, as the menu slots' digits
		GameTheme.set_font(fk, 1)
		fk.theme_type_variation = &"HudLabel"
		fk.text = "F"
		fk.modulate = Color(1, 1, 1, 0.9)
		fk.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		fk.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		fk.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.add_child(fk)
	recent_box.visible = false
	bar = _tray()
	add_child(bar)
	bar.name = "Bar"
	var row := bar.get_child(0)
	for i in SLOTS:
		var s := _well(row)
		s.name = "Menu%d" % (i + 1)
		s.gui_input.connect(_on_slot_input.bind(i))
		_icons.append(_icon(s))
		var n := Label.new()                       # key hint: light outlined digit, top-left (as the old hotbar)
		GameTheme.set_font(n, 1)
		n.theme_type_variation = &"HudLabel"
		n.text = str(i + 1)
		n.modulate = Color(1, 1, 1, 0.9)
		n.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		n.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.add_child(n)
		_keys.append(n)
		var lk := TextureRect.new()                # padlock, bottom-right, only while locked
		lk.texture = lock_icon()
		lk.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		lk.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		lk.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		GameTheme.set_min(lk, Vector2(9, 10))
		lk.size_flags_horizontal = Control.SIZE_SHRINK_END
		lk.size_flags_vertical = Control.SIZE_SHRINK_END
		lk.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lk.visible = false
		s.add_child(lk)
		_locks.append(lk)
		slots.append(s)
		_locked.append(false)
		_tips.append("")
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	_build_more()
	_build_hint()

## Wire the bar to its registry and put the popups under `parent` (live, outside the draw cache).
func setup(reg, parent: Control) -> void:
	registry = reg
	popup_parent = parent
	_hint_layer = CanvasLayer.new()
	_hint_layer.name = "MenuHintLayer"
	_hint_layer.layer = HINT_LAYER
	_hint_root = Control.new()
	_hint_root.name = "MenuHintRoot"
	_hint_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hint_layer.add_child(_hint_root)
	_hint_root.add_child(more)            # over the health bar (survival HUD, its own layer), which drew across a row
	_hint_root.add_child(hint_box)
	parent.add_child(_hint_layer)
	if not reg.changed.is_connected(_on_registry_changed):
		reg.changed.connect(_on_registry_changed)
	_on_registry_changed()

func _on_registry_changed() -> void:
	for i in SLOTS:
		var e: Dictionary = registry.entry(i) if registry != null else {}
		_icons[i].texture = MenuIcons.texture(String(e.get("icon", e.get("id", ""))))
		_tips[i] = ""
	refresh_locks()

## A SlotBar tray holding a row of wells (cols 0) or a grid of `cols` columns. Not parented here.
func _tray(cols := 0) -> PanelContainer:
	var t := PanelContainer.new()
	t.theme_type_variation = &"SlotBar"
	t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row: Container = HBoxContainer.new()
	if cols > 0:
		row = GridContainer.new()
		row.columns = cols
	GameTheme.set_sep(row, 1)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.add_child(row)
	return t

func _well(row: Node) -> PanelContainer:
	var s := PanelContainer.new()
	s.theme_type_variation = &"Slot"
	s.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(s)
	return s

func _icon(s: Control) -> TextureRect:
	var ic := TextureRect.new()
	GameTheme.set_min(ic, Vector2(16, 16))
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.add_child(ic)
	return ic

func _build_more() -> void:
	more = PanelContainer.new()
	more.name = "MorePopup"
	more.theme_type_variation = &"GamePanel"
	more.mouse_filter = Control.MOUSE_FILTER_STOP
	more.visible = false
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 2)
	more.add_child(col)
	for it in MORE_ITEMS:
		var b := Button.new()
		b.theme_type_variation = &"GameButton"
		b.text = String(it[1])
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		GameTheme.set_font(b, 1)
		b.pressed.connect(_on_more.bind(String(it[0])))
		col.add_child(b)
		more_buttons[String(it[0])] = b

func _build_hint() -> void:
	hint_box = PanelContainer.new()
	hint_box.name = "MenuHint"
	hint_box.theme_type_variation = &"GameTooltip"
	hint_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_box.visible = false
	hint_label = Label.new()
	GameTheme.set_font(hint_label, 1)
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_box.add_child(hint_label)

# --- Input ----------------------------------------------------------------------------------------------

func _on_slot_input(e: InputEvent, i: int) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		slot_pressed.emit(i)
		accept_event()

func _on_recent_input(e: InputEvent, i: int) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and i < recent.size():
		recent_pressed.emit(String(recent[i]))
		accept_event()

func _on_more(action: String) -> void:
	close_more()
	more_pressed.emit(action)

# --- More popup ----------------------------------------------------------------------------------------

func open_more() -> void:
	_sync_hint_layer()
	more.visible = true
	_place_popups()

func close_more() -> void:
	more.visible = false

func more_open() -> bool:
	return more.visible

# --- State from main ------------------------------------------------------------------------------------

## The building in hand and the recent strip (main owns both; ids are validated there).
## lv, off_lv: the level each is held at (-1 = its first).
func set_hand(kind: String, recent_ids: Array, lv := -1, off_lv := -1) -> void:
	var changed := kind != hand or lv != hand_lv
	hand = kind
	hand_lv = lv
	if recent_ids != recent or off_lv != recent_lv:
		recent = recent_ids.duplicate()
		recent_lv = off_lv
		for i in RECENT_MAX:
			var id: String = String(recent[i]) if i < recent.size() else ""
			_recent_slots[i].visible = id != ""
			_recent_icons[i].texture = Inventory.icon(id) if id != "" else null
			_recent_tip(i)
	for i in RECENT_MAX:
		var sel := i < recent.size() and String(recent[i]) == hand and hand != ""
		var v: StringName = &"SlotSelected" if sel else &"Slot"
		if _recent_slots[i].theme_type_variation != v:
			_recent_slots[i].theme_type_variation = v
	var show := not recent.is_empty()            # lane qol: the off-hand shows whenever it holds a building
	if show != recent_box.visible or (show and recent.size() != _placed_n):
		recent_box.visible = show
		place_recent()
	if changed:
		var e := Contract.entry(hand)
		item_name.text = "Hand" if e.is_empty() else "%s   (%s)" % [
			e.name if lv < 0 else Contract.held_name(hand, lv), Contract.cost_text(Contract.held_price(_sim, hand, lv, e.cost))]
		_name_t = NAME_SHOW_S
		item_name.visible = true

func _recent_tip(i: int) -> void:
	var id: String = String(recent[i]) if i < recent.size() else ""
	var e := Contract.entry(id)
	_recent_slots[i].tooltip_text = "" if e.is_empty() else "Off-hand: %s\n%s\nF, the wheel or a click: swap hands" % [
		e.name if recent_lv < 0 else Contract.held_name(id, recent_lv),
		Contract.cost_text(Contract.held_price(_sim, id, recent_lv, e.cost))]

## The recent strip's spot: on the bar's row (bottom-aligned with it), its right edge RECENT_RIGHT_ART left of
## the screen centre, growing left and up (1 row up to RECENT_COLS buildings, then 2). Called on a show / count
## change and by the owner's layout (a rescale changes the wells' size).
var _placed_n := -1
func place_recent() -> void:
	_placed_n = recent.size()
	if not recent_box.is_inside_tree():
		return
	var k := GameTheme.ui_scale
	recent_box.reset_size()
	var sz := recent_box.get_combined_minimum_size()
	recent_box.anchor_left = 0.5
	recent_box.anchor_right = 0.5
	recent_box.anchor_top = 1.0
	recent_box.anchor_bottom = 1.0
	recent_box.offset_right = -RECENT_RIGHT_ART * k
	recent_box.offset_left = recent_box.offset_right - sz.x
	recent_box.offset_bottom = -4 * k
	recent_box.offset_top = recent_box.offset_bottom - sz.y

## Locks + tooltips of the menu slots and the dimming of recent buildings still to research. Touches a
## control only when its state changed (main's 4 Hz HUD refresh calls it).
func refresh_locks(sim = null) -> void:
	_sim = sim if sim != null else _sim
	if registry == null:
		return
	if sim != null:
		var nc := "" if Contract.has_colony(sim) else Contract.NO_COLONY
		if nc != registry.no_colony:         # lane space2: the locked slots say the other reason
			registry.no_colony = nc
			for i in SLOTS:
				_tips[i] = ""
	for i in SLOTS:
		var lk: bool = not registry.is_unlocked(i)
		if lk == _locked[i] and _open != -2 and _tips[i] != "":
			continue                     # unchanged: no string work (tooltip + hint rebuild on a lock change)
		_locked[i] = lk
		_icons[i].modulate.a = LOCKED_ALPHA if lk else 1.0
		_locks[i].visible = lk
		_modulated()
		var e: Dictionary = registry.entry(i)
		var t := "%s  (%d)\n%s" % [String(e.get("name", "")), i + 1, slot_tip(i)]
		if lk:
			t += "\n" + String(registry.hint(i))
		_tips[i] = t
		slots[i].tooltip_text = t
	if sim != null:
		if recent.has("outpost"):
			var op := Contract.cost_text(Contract.price(sim, "outpost", {}))
			if op != _op_price:
				_op_price = op
				_recent_tip(recent.find("outpost"))
		var tn := Inventory._tech_key(sim)
		if tn != _recent_tech or recent != _recent_dimmed:   # research or the strip changed: re-dim
			_recent_tech = tn
			_recent_dimmed = recent.duplicate()
			for i in mini(recent.size(), RECENT_MAX):
				var a := LOCKED_ALPHA if not Contract.is_unlocked(sim, String(recent[i])) else 1.0
				if _recent_icons[i].modulate.a != a:
					_recent_icons[i].modulate.a = a
					_modulated()
	sync_open()

## The slot's one-line "what it does" (look-lk5b #6). A citizens world swaps slots 4 and 6 (its slot 6 is named
## Government there), so those two follow the screen actually behind them.
func slot_tip(i: int) -> String:
	var id := String(registry.entry(i).get("id", "")) if registry != null else ""
	var cit: bool = registry != null and String(registry.entry(MenuRegistry.ORDER.find("economy")).get("name", "")) == MenuRegistry.NAME_ECONOMY_CIT
	if cit and id == "people":
		return TIP_PEOPLE_CIT
	if cit and id == "economy":
		return TIP_GOV
	return String(TIPS.get(id, ""))

## Draw the open menu's slot framed (called every frame: one poll of the registry, a change restyles 2 slots).
func sync_open() -> void:
	if registry == null:
		return
	var o: int = registry.open_slot()
	if o == _open:
		return
	_open = o
	for i in SLOTS:
		var v: StringName = &"SlotSelected" if i == o else &"Slot"
		if slots[i].theme_type_variation != v:
			slots[i].theme_type_variation = v
	_modulated()                         # explicit re-render too (the draw signal only comes with the next frame)

func open_index() -> int:
	return _open if _open >= 0 else -1

## A locked slot was pressed: its hint in a bubble above it for HINT_S.
func show_hint(i: int) -> void:
	if registry == null or i < 0 or i >= SLOTS:
		return
	var e: Dictionary = registry.entry(i)
	GameTheme.set_note(hint_label, "%s: %s" % [String(e.get("name", "")), String(registry.hint(i))])
	_sync_hint_layer()
	hint_box.reset_size()
	_hint_slot = i
	_hint_t = HINT_S
	hint_box.visible = true
	_place_popups()

## A press that opened (or ran) menu `i`: its key and name in the hint bubble over the slot for FLASH_S
## (names otherwise show on hover only; the bubble is outside the draw cache, so nothing re-renders).
func flash_name(i: int) -> void:
	if registry == null or i < 0 or i >= SLOTS:
		return
	hint_label.text = "%d  %s" % [i + 1, String(registry.entry(i).get("name", ""))]
	_sync_hint_layer()
	hint_box.reset_size()
	_hint_slot = i
	_hint_t = FLASH_S
	hint_box.visible = true
	_place_popups()
	if hint_box.visible and _over_screen(hint_box.get_global_rect()):
		_hint_t = 0.0                    # the opened menu is a full screen: it names itself; the flash would peek under it
		hint_box.visible = false

## The hint layer borrows the HUD root's theme (looked up only when a bubble shows) and hides with the HUD,
## as it did when the bubble was a child of the HUD root.
func _sync_hint_layer() -> void:
	if _hint_root == null or popup_parent == null:
		return
	var n: Node = popup_parent
	while n != null:
		if n is Control and (n as Control).theme != null:
			if _hint_root.theme != (n as Control).theme:
				_hint_root.theme = (n as Control).theme
			break
		n = n.get_parent()
	_hint_layer.visible = popup_parent.is_visible_in_tree()

## A full screen kept above the bar (fit_above: People, Tech, Trade) is open in this viewport and overlaps `r`.
func _over_screen(r: Rect2) -> bool:
	var vp := get_viewport()
	for c in _fitted:
		if is_instance_valid(c) and c.is_inside_tree() and c.get_viewport() == vp and c.is_visible_in_tree() \
				and c.get_global_rect().intersects(r):
			return true
	return false

func _process(delta: float) -> void:
	# Opens come through main.press_menu (it syncs); per frame only the open slot is re-checked (a screen can
	# close itself), and refresh_locks re-polls every slot at 4 Hz.
	if _open >= 0 and not registry.is_open(_open):
		sync_open()
	if _hint_t > 0.0:
		_hint_t -= delta
		if _hint_t <= 0.0:
			hint_box.visible = false
	if (_hint_t > 0.0 or more.visible) and _hint_layer != null and _hint_layer.visible != popup_parent.is_visible_in_tree():
		_hint_layer.visible = popup_parent.is_visible_in_tree()   # the HUD hid (or came back) under the bubble or More
	_fade_name(delta)

func _fade_name(delta: float) -> void:
	if _name_t <= 0.0 and not item_name.visible:
		return
	_name_t -= delta
	var a := clampf(_name_t / 0.5, 0.0, 1.0)
	if item_name.modulate.a != a:
		item_name.modulate.a = a
		_modulated()                     # a modulate change sends no redraw signal
	item_name.visible = a > 0.0

func _modulated() -> void:
	if on_modulate.is_valid():
		on_modulate.call()

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_place_popups.call_deferred()

## The More popup sits above slot 9 (right edges aligned), the hint above the pressed slot; both kept on screen.
func _place_popups() -> void:
	if not is_inside_tree() or popup_parent == null:
		return
	var view := get_viewport_rect().size
	var m := GameTheme.px(2)
	var br := bar.get_global_rect()
	if more.visible:
		more.reset_size()
		var p := Vector2(br.end.x - more.size.x, br.position.y - more.size.y - m)
		more.global_position = p.clamp(Vector2(m, m), (view - more.size - Vector2(m, m)).max(Vector2(m, m)))
	if hint_box.visible and _hint_slot >= 0:
		hint_box.reset_size()
		var sr: Rect2 = slots[_hint_slot].get_global_rect()
		var p := Vector2(sr.get_center().x - hint_box.size.x * 0.5, br.position.y - hint_box.size.y - m)
		if more.visible:
			# QA run 1 V-11: "9  More" sat over the popup's last row (Overview): it goes left of the popup instead
			var mr := Rect2(more.global_position, more.size)
			if Rect2(p, hint_box.size).intersects(mr):
				p.x = mr.position.x - m - hint_box.size.x
		if hint_clear.is_valid():
			p.y = lift_over(p, hint_box.size, hint_clear.call(), m)
		hint_box.global_position = p.clamp(Vector2(m, m), (view - hint_box.size - Vector2(m, m)).max(Vector2(m, m)))

## The y at which a box of size `sz` at `p` is above every rect it would cover. Going over one can put it on the
## next, so it looks again until nothing is covered (each rect lifts it at most once).
static func lift_over(p: Vector2, sz: Vector2, rects: Array, m: float) -> float:
	for _pass in rects.size():
		var y := p.y
		for r: Rect2 in rects:
			if Rect2(p, sz).intersects(r):
				p.y = minf(p.y, r.position.y - sz.y - m)
		if p.y == y:
			break
	return p.y

## The bar itself (screen rect).
func bar_rect() -> Rect2:
	return bar.get_global_rect()

## Screen px kept free at the bottom for the bar at viewport size `vp`.
static func reserve_px(vp: Vector2) -> float:
	return float(RESERVE_ART * GameTheme.scale_for(vp))

## Keep a full-screen menu's root above the bar (so the bar stays visible and clickable while it is open):
## sets the bottom offset now and on every resize. The resize hook lives only while `c` is in the tree: it is
## dropped when `c` leaves it (or is freed) and re-added if `c` re-enters, so a freed menu leaves no connection
## behind on the viewport (a leaked lambda would log "Lambda capture was freed" on every later resize).
static var _fitted: Array = []           # the roots fit_above keeps above the bar (the flash stays off them)

static func fit_above(c: Control) -> void:
	_fitted = _fitted.filter(func(x): return is_instance_valid(x))
	_fitted.append(c)
	var fit := func():
		if is_instance_valid(c) and c.is_inside_tree():
			c.offset_bottom = -reserve_px(c.get_viewport().get_visible_rect().size)
	var hook := func():                  # entered a tree: fit now and on every resize of its viewport
		fit.call()
		var vp := c.get_viewport()
		if not vp.size_changed.is_connected(fit):
			vp.size_changed.connect(fit)
	var unhook := func():                # leaving the tree (also on free): drop the resize hook
		var vp := c.get_viewport()
		if vp != null and vp.size_changed.is_connected(fit):
			vp.size_changed.disconnect(fit)
	c.tree_entered.connect(hook)
	c.tree_exiting.connect(unhook)
	if c.is_inside_tree():
		hook.call()

## Small padlock for a locked slot (9x10, cached).
static func lock_icon() -> Texture2D:
	if _lock_tex != null:
		return _lock_tex
	var im := Px.img(9, 10)
	Px.rect(im, 3, 2, 1, 3, P.METAL[3])           # shackle
	Px.rect(im, 5, 2, 1, 3, P.METAL[2])
	Px.put(im, 4, 1, P.METAL[3])
	Px.rect(im, 2, 4, 5, 4, P.BRASS[2])           # body
	Px.rect(im, 2, 4, 5, 1, P.BRASS[3])
	Px.rect(im, 2, 7, 5, 1, P.BRASS[1])
	Px.put(im, 4, 5, P.INK)                       # keyhole
	Px.outline(im, P.INK)
	_lock_tex = ImageTexture.create_from_image(im)
	return _lock_tex
