extends CanvasLayer
## Home screen flow. The chosen home design (ui/home/designs/<id>/design.tscn; a hidden basic one only if that fails)
## fills the screen; its Singleplayer / Options / Quit open the world list, the Options panel, or quit.
## Sub-pages sit on a dim overlay above the design: worlds (list + Play / Create New World / Rename /
## Delete / Back), create, rename, delete (confirm), options. Esc = back() (sub-page -> parent page).
## main.gd sets store / settings / prefs / seed_hint / version_text before add_child, then listens to
## play_world(id) (an existing world) and new_world(id) (just created: meta saved, no sim save yet).

signal play_world(id: String)
signal new_world(id: String)
signal quit_pressed
signal host_world(id: String)                  # lane lockstep: multiplayer
signal join_world(code: String, name: String)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const Defs = preload("res://sim/defs.gd")
const Names = preload("res://sim/names.gd")
const Session = preload("res://net/session.gd")   # lane lockstep: the --mp gate + the saved player name
const GameTheme = preload("res://ui/game_theme.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")
const WorldStore = preload("res://game/world_store.gd")

const SEP := "  |  "   # planet | difficulty; ASCII so the pixel font has it (a middle dot drew as tofu)

const DIFF_TEXT := [
	"No night creatures. Cold nights and storms only slow people down.",
	"Night creatures and the cold can knock colonists down, but they always recover. You can't lose.",
	"The cold, storms and night creatures kill. Lose every colonist and the colony is lost.",
]
const DEFAULT_PLANET := "Veyra"
const PARENT := {"worlds": "home", "options": "home", "create": "worlds", "rename": "worlds", "delete": "worlds", "join": "worlds"}

var store                        # game/world_store.gd
var settings                     # ui/settings.gd
var prefs                        # ui/ui_prefs.gd (main calls load_cfg)
var seed_hint := ""              # --seed pre-fills the Create New World seed box
var version_text := GameVersion.text()
var design: Node                 # the current design root

var _design_id := ""
var _page := "home"
var _overlay: Control
var _pages := {}
var _options: Control
# World list
var _list: VBoxContainer
var _empty_label: Label
var _rows := {}                  # id -> row Button
var _selected := ""
var _play_btn: Button
var _rename_btn: Button
var _delete_btn: Button
var _create_btn: Button
# Create New World
var _name_edit: LineEdit
var _seed_edit: LineEdit
var _seed_note: Label
var _planet_edit: LineEdit
var _diff_buttons: Array = []
var _diff_label: Label
var _difficulty := Defs.Difficulty.CHILL
var _random_seed_pick := 0
var _variant := 0
var _planet_custom := false
# Lane sandbox: World type (Survival / Sandbox); sandbox start (Empty land / Developed town) + Instant build.
# Saved in meta.json as optional keys: world_type "sandbox", sandbox_start "empty"|"town", instant_build.
var world_type := "survival"
var sandbox_start := "town"
var instant_build := true
var _type_buttons: Array = []
var _start_buttons: Array = []
var _sandbox_box: VBoxContainer
var _instant_btn: Button
var _citizens_box: HBoxContainer   # lane cit-bal: the citizens toggle (survival worlds; bound to prefs.citizens)
var _citizens_btn: Button
var _type_label: Label
const WORLD_TYPES := ["survival", "sandbox"]
const WORLD_TYPE_NAMES := ["Survival", "Sandbox"]
const SANDBOX_STARTS := ["empty", "town"]
const SANDBOX_START_NAMES := ["Empty land", "Developed town"]
const TYPE_TEXT := {
	"survival": "The real game: gather, build and research your way up.",
	"sandbox": "Test world: unlimited resources, every tech researched, every menu open. People still live as usual.",
}
# Rename / delete
var _rename_edit: LineEdit
var _delete_label: Label

func _ready() -> void:
	layer = 20
	_overlay = Control.new()
	_overlay.name = "Overlay"
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	GameTheme.apply(_overlay)
	add_child(_overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.03, 0.06, 0.74)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.add_child(dim)
	_pages["worlds"] = _page_worlds()
	_pages["create"] = _page_create()
	_pages["rename"] = _page_rename()
	_pages["delete"] = _page_delete()
	if Session.mp_enabled():
		_pages["join"] = _page_join()     # lane lockstep: only with --mp (hidden from players until the tunnel is live)
	_options = OptionsPanel.new()
	_options.name = "Options"
	_options.settings = settings
	_options.prefs = prefs
	_options.closed.connect(func(): show_page("home"))
	_options.design_changed.connect(set_design)
	_pages["options"] = _center(_options)
	var first := ""
	if prefs != null:
		first = String(prefs.home_design)
	var resolved := HomeLoader.resolve(first)    # "basic", a missing design or "" -> the default design
	if prefs != null and resolved != first:
		prefs.home_design = resolved
		prefs.save_cfg()
	_apply_design(resolved)
	show_page("home")

# --- Design -----------------------------------------------------------------------

func design_id() -> String:
	return _design_id

## Swap the home design live (Options' picker) and remember it.
func set_design(id: String) -> void:
	_apply_design(id)
	if prefs != null:
		prefs.home_design = HomeLoader.resolve(id) if _design_id == HomeLoader.FALLBACK_ID else _design_id
		prefs.save_cfg()

func _apply_design(id: String) -> void:
	if design != null:
		remove_child(design)
		design.queue_free()
	design = HomeLoader.load_design(id)
	_design_id = String(design.get_meta("design_id", HomeLoader.FALLBACK_ID))
	_set_if_has(design, "planet_name", _home_planet())
	_set_if_has(design, "version_text", version_text)
	design.connect("singleplayer_pressed", func(): show_page("worlds"))
	design.connect("options_pressed", func(): show_page("options"))
	design.connect("quit_pressed", func(): quit_pressed.emit())
	if design is Control:
		GameTheme.apply(design)
	add_child(design)
	move_child(design, 0)
	if design is Control:
		(design as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_lock_design(_page != "home")
	if _page == "home" and visible:
		_focus_design()

static func _set_if_has(n: Object, prop: String, value) -> void:
	for p in n.get_property_list():
		if p.name == prop:
			n.set(prop, value)
			return

func _home_planet() -> String:
	if store != null:
		var w: Array = store.list_worlds()
		if not w.is_empty():
			var p := WorldStore.clean_text(String(w[0].get("planet_name", "")))
			return p if p != "" else DEFAULT_PLANET
	return DEFAULT_PLANET

## While a sub-page is open the design keeps animating but can't take keyboard focus.
func _lock_design(locked: bool) -> void:
	if design is Control:
		(design as Control).focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if locked else Control.FOCUS_BEHAVIOR_INHERITED

func _focus_design() -> void:
	if design == null or not design.is_inside_tree():
		return
	if design.has_method("focus_first"):
		design.call("focus_first")
		return
	var b := _first_button(design)
	if b:
		b.grab_focus()

static func _first_button(n: Node) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).is_visible_in_tree() and (c as Button).focus_mode != Control.FOCUS_NONE:
			return c
		var r := _first_button(c)
		if r:
			return r
	return null

# --- Pages --------------------------------------------------------------------------

func open() -> void:
	visible = true
	_selected = ""                 # the list starts on the most recently played world
	_set_if_has(design, "planet_name", _home_planet())
	show_page("home")

func current_page() -> String:
	return _page

## Esc: a sub-page goes to its parent page; home does nothing.
func back() -> void:
	if _page != "home":
		show_page(PARENT.get(_page, "home"))

func show_page(name: String) -> void:
	if name != "home" and not _pages.has(name):
		return
	_page = name
	_overlay.visible = name != "home"
	for k in _pages:
		_pages[k].visible = k == name
	_lock_design(name != "home")
	match name:
		"home":
			_set_if_has(design, "planet_name", _home_planet())
			_focus_design()
		"worlds":
			_refresh_worlds()
		"create":
			_open_create()
		"rename":
			var m := _sel_meta()
			_rename_edit.text = row_name(m)
			_rename_edit.grab_focus()
			_rename_edit.select_all()
		"delete":
			var m2 := _sel_meta()
			_delete_label.text = "Delete \"%s\"?\nThe world and its saves are gone for good." % row_name(m2)
			_pages["delete"].find_child("ConfirmDelete", true, false).grab_focus()
		"options":
			_options.open()
		"join":
			_join_code.grab_focus()

func _center(content: Control) -> Control:
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_child(content)
	_overlay.add_child(c)
	return c

## A GamePanel page: returns the inner VBox (the page root is its CenterContainer).
func _panel(title: String, width: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = &"GamePanel"
	p.custom_minimum_size = Vector2(width, 0)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 18)
	p.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	m.add_child(v)
	_label(v, title, 30).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center(p)
	return v

static func _page_root(v: Control) -> Control:
	return v.get_parent().get_parent().get_parent()

func _label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable, min_w := 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.name = text.replace(" ", "")
	b.theme_type_variation = &"GameButton"
	b.custom_minimum_size = Vector2(min_w, 44)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _hrow(parent: Node, sep := 10) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	parent.add_child(h)
	return h

# --- World list -----------------------------------------------------------------------

func _page_worlds() -> Control:
	var v := _panel("Select World", 760)
	var sc := ScrollContainer.new()
	sc.custom_minimum_size = Vector2(0, 330)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	sc.add_child(_list)
	_empty_label = _label(v, "No worlds yet. Create one and land on your first planet.", 17)
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var r1 := _hrow(v)
	_play_btn = _button(r1, "Play Selected World", play_selected)
	_create_btn = _button(r1, "Create New World", func(): show_page("create"))
	var r2 := _hrow(v)
	_rename_btn = _button(r2, "Rename", func(): show_page("rename"))
	_delete_btn = _button(r2, "Delete", func(): show_page("delete"))
	_button(r2, "Back", back)
	if Session.mp_enabled():                   # lane lockstep: multiplayer, only with --mp for now
		var r3 := _hrow(v)
		_button(r3, "Host Selected World", _host_pressed)
		_button(r3, "Join a Friend", func(): show_page("join"))
	return _page_root(v)

func _refresh_worlds() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_rows.clear()
	var worlds: Array = store.list_worlds() if store != null else []
	_empty_label.visible = worlds.is_empty()
	var group := ButtonGroup.new()
	for m in worlds:
		var row := _world_row(m, group)
		_list.add_child(row)
		_rows[String(m.id)] = row
	if not _rows.has(_selected):
		_selected = String(worlds[0].id) if not worlds.is_empty() else ""
	select_world(_selected)
	if _selected != "":
		_rows[_selected].grab_focus()
	else:
		_create_btn.grab_focus()

func _world_row(m: Dictionary, group: ButtonGroup) -> Button:
	var id := String(m.id)
	var b := Button.new()
	b.name = "World_" + id
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.button_group = group
	b.custom_minimum_size = Vector2(0, 70)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mc := MarginContainer.new()
	mc.set_anchors_preset(Control.PRESET_FULL_RECT)
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right"]:
		mc.add_theme_constant_override("margin_" + side, 16)
	b.add_child(mc)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mc.add_child(h)
	var left := VBoxContainer.new()
	left.alignment = BoxContainer.ALIGNMENT_CENTER
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(left)
	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(right)
	var nrow := HBoxContainer.new()
	nrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nrow.add_theme_constant_override("separation", 10)
	left.add_child(nrow)
	var nl := _row_label(nrow, row_name(m), 20, HORIZONTAL_ALIGNMENT_LEFT)
	nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if is_sandbox(m):                            # lane sandbox: a small tag after the name
		nl.size_flags_horizontal = Control.SIZE_FILL
		var tag := _sandbox_tag(nrow)
		tag.name = "SandboxTag"
	_row_label(left, row_detail(m), 15, HORIZONTAL_ALIGNMENT_LEFT).modulate = Color(1, 0.88, 0.7)
	_row_label(right, "Last played " + fmt_date(int(m.get("last_played", 0))), 14, HORIZONTAL_ALIGNMENT_RIGHT)
	_row_label(right, "Played " + fmt_duration(int(m.get("play_time", 0))), 14, HORIZONTAL_ALIGNMENT_RIGHT).modulate = Color(1, 1, 1, 0.75)
	b.pressed.connect(func(): select_world(id))
	b.focus_entered.connect(func(): select_world(id))
	b.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.double_click and e.button_index == MOUSE_BUTTON_LEFT:
			select_world(id)
			play_selected())
	return b

## World-list row text, only glyphs the pixel font has (old saves may hold any Unicode).
static func row_name(m: Dictionary) -> String:
	var n := WorldStore.clean_text(String(m.get("name", "")))
	return n if n != "" else String(m.get("id", "World"))

static func is_sandbox(m: Dictionary) -> bool:
	return String(m.get("world_type", "")) == "sandbox"

## The "Sandbox" tag on a world-list row: a small amber chip.
func _sandbox_tag(parent: Node) -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = GameTheme.AMBER
	sb.border_color = GameTheme.PAPER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	sb.anti_aliasing = false
	p.add_theme_stylebox_override("panel", sb)
	parent.add_child(p)
	var l := _label(p, "Sandbox", 13)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p

static func row_detail(m: Dictionary) -> String:
	var diff := int(m.get("difficulty", 1))
	var dname: String = Defs.DIFFICULTY_NAMES[clampi(diff, 0, Defs.DIFFICULTY_NAMES.size() - 1)]
	return "Planet %s%s%s" % [WorldStore.clean_text(String(m.get("planet_name", ""))), SEP, dname]

func _row_label(parent: Node, text: String, size: int, align: HorizontalAlignment) -> Label:
	var l := _label(parent, text, size)
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if align == HORIZONTAL_ALIGNMENT_LEFT:      # long names trim; the right column keeps its width
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.ellipsis_char = "."      # the default U+2026 is not in the pixel font
	return l

static func fmt_date(unix: int) -> String:
	if unix <= 0:
		return "never"
	var d := Time.get_datetime_dict_from_unix_time(unix + _tz_offset())
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%s %d, %02d:%02d" % [MONTHS[int(d.month) - 1], int(d.day), int(d.hour), int(d.minute)]

static func _tz_offset() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60

static func fmt_duration(sec: int) -> String:
	if sec < 60:
		return "<1m"
	var h := floori(sec / 3600.0)
	var mins := floori((sec % 3600) / 60.0)
	return "%dh %dm" % [h, mins] if h > 0 else "%dm" % mins

## Test hook + row click: select a world in the list (no-op for unknown ids).
func select_world(id: String) -> void:
	_selected = id if _rows.has(id) else ""
	for k in _rows:
		_rows[k].set_pressed_no_signal(k == _selected)
	var none := _selected == ""
	_play_btn.disabled = none
	_rename_btn.disabled = none
	_delete_btn.disabled = none

func selected_world() -> String:
	return _selected

func _sel_meta() -> Dictionary:
	return store.world_meta(_selected) if store != null and _selected != "" else {}

func play_selected() -> void:
	if _selected != "" and store != null and not store.world_meta(_selected).is_empty():
		play_world.emit(_selected)

# --- Create New World -------------------------------------------------------------

func _page_create() -> Control:
	var v := _panel("Create New World", 620)
	_name_edit = _field(v, "World name", "New World")
	_name_edit.name = "WorldName"
	var trow := _field_row(v, "World type")          # lane sandbox
	_type_buttons = _choice_buttons(trow, "Type_", WORLD_TYPE_NAMES, func(i: int): set_world_type(WORLD_TYPES[i]))
	_type_label = _label(v, "", 15)
	_type_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sandbox_box = VBoxContainer.new()
	_sandbox_box.name = "SandboxOptions"
	_sandbox_box.add_theme_constant_override("separation", 10)
	v.add_child(_sandbox_box)
	var strow := _field_row(_sandbox_box, "Start")
	_start_buttons = _choice_buttons(strow, "Start_", SANDBOX_START_NAMES, func(i: int): set_sandbox_start(SANDBOX_STARTS[i]))
	var irow := _field_row(_sandbox_box, "Building")
	_instant_btn = Button.new()
	_instant_btn.name = "InstantBuild"
	_instant_btn.theme_type_variation = &"GameButton"
	_instant_btn.toggle_mode = true
	_instant_btn.custom_minimum_size = Vector2(0, 40)
	_instant_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mark_selected_style(_instant_btn)
	_instant_btn.toggled.connect(func(on: bool): set_instant_build(on))
	irow.add_child(_instant_btn)
	_citizens_box = _field_row(v, "Citizens")      # lane cit-bal: the saved setting /citizens on|off also sets
	_citizens_box.name = "CitizensRow"
	_citizens_btn = Button.new()
	_citizens_btn.name = "Citizens"
	_citizens_btn.theme_type_variation = &"GameButton"
	_citizens_btn.toggle_mode = true
	_citizens_btn.custom_minimum_size = Vector2(0, 40)
	_citizens_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mark_selected_style(_citizens_btn)
	_citizens_btn.toggled.connect(func(on: bool): set_citizens(on))
	_citizens_box.add_child(_citizens_btn)
	set_world_type("survival")
	var srow := _field_row(v, "Seed")
	_seed_edit = LineEdit.new()
	_seed_edit.name = "Seed"
	_seed_edit.placeholder_text = "random"
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.text_changed.connect(func(_t: String): _seed_changed())
	srow.add_child(_seed_edit)
	_seed_note = _label(v, "", 14)
	_seed_note.modulate = Color(1, 1, 1, 0.7)
	var drow := _field_row(v, "Difficulty")
	var group := ButtonGroup.new()
	for i in Defs.DIFFICULTY_NAMES.size():
		var b := Button.new()
		b.text = Defs.DIFFICULTY_NAMES[i]
		b.name = "Diff_" + Defs.DIFFICULTY_NAMES[i]
		b.theme_type_variation = &"GameButton"
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(0, 40)
		_mark_selected_style(b)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var idx := i
		b.pressed.connect(func(): set_difficulty(idx))
		drow.add_child(b)
		_diff_buttons.append(b)
	_diff_label = _label(v, "", 15)
	_diff_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_diff_label.custom_minimum_size = Vector2(0, 44)
	set_difficulty(Defs.Difficulty.CHILL)
	var prow := _field_row(v, "Planet name")
	_planet_edit = LineEdit.new()
	_planet_edit.name = "PlanetName"
	_planet_edit.max_length = 24
	_planet_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_planet_edit.text_changed.connect(func(_t: String): _planet_custom = true)
	prow.add_child(_planet_edit)
	var rr := Button.new()
	rr.name = "Reroll"
	rr.text = "Reroll"
	rr.theme_type_variation = &"GameButton"
	rr.custom_minimum_size = Vector2(110, 40)
	rr.pressed.connect(reroll_planet)
	prow.add_child(rr)
	var brow := _hrow(v)
	_button(brow, "Create New World", create_from_page).name = "Create"
	_button(brow, "Cancel", back)
	return _page_root(v)

## Lane sandbox: a row of toggle buttons in one group (the difficulty buttons' look); cb(index) on press.
func _choice_buttons(row: HBoxContainer, prefix: String, names: Array, cb: Callable) -> Array:
	var group := ButtonGroup.new()
	var out: Array = []
	for i in names.size():
		var b := Button.new()
		b.text = names[i]
		b.name = prefix + String(names[i]).replace(" ", "")
		b.theme_type_variation = &"GameButton"
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(0, 40)
		_mark_selected_style(b)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var idx := i
		b.pressed.connect(func(): cb.call(idx))
		row.add_child(b)
		out.append(b)
	return out

func set_world_type(t: String) -> void:
	world_type = t if WORLD_TYPES.has(t) else "survival"
	for j in _type_buttons.size():
		_type_buttons[j].set_pressed_no_signal(WORLD_TYPES[j] == world_type)
	_type_label.text = TYPE_TEXT[world_type]
	_sandbox_box.visible = world_type == "sandbox"
	_citizens_box.visible = world_type != "sandbox"   # a sandbox world keeps the old colony
	set_sandbox_start(sandbox_start)
	set_instant_build(instant_build)
	_show_citizens()

func set_sandbox_start(st: String) -> void:
	sandbox_start = st if SANDBOX_STARTS.has(st) else "town"
	for j in _start_buttons.size():
		_start_buttons[j].set_pressed_no_signal(SANDBOX_STARTS[j] == sandbox_start)

## Lane cit-bal: new survival worlds land with self-running citizens (on) or the old colony (off). Saved at once in
## the ui prefs (game/citizens_new_worlds, default on), the same setting /citizens on|off writes.
func set_citizens(on: bool) -> void:
	if prefs != null:
		prefs.citizens = on
		prefs.save_cfg()
	_show_citizens()

func citizens_on() -> bool:
	return prefs == null or bool(prefs.citizens)

func _show_citizens() -> void:
	if _citizens_btn == null:
		return
	var on := citizens_on()
	_citizens_btn.set_pressed_no_signal(on)
	_citizens_btn.text = "Self-running citizens: On" if on else "Self-running citizens: Off"

func set_instant_build(on: bool) -> void:
	instant_build = on
	_instant_btn.set_pressed_no_signal(on)
	_instant_btn.text = "Instant build: On" if on else "Instant build: Off"

## Toggle buttons: the chosen one gets a light fill and a thick paper border (the theme's pressed amber is too subtle).
static func _mark_selected_style(b: Button) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = GameTheme.AMBER.lightened(0.3)
	sb.border_color = GameTheme.PAPER
	sb.set_border_width_all(4)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.anti_aliasing = false
	b.add_theme_stylebox_override("pressed", sb)
	b.add_theme_stylebox_override("hover_pressed", sb)

func _field_row(parent: Node, label: String) -> HBoxContainer:
	var h := _hrow(parent, 12)
	var l := _label(h, label, 17)
	l.custom_minimum_size = Vector2(130, 0)
	return h

func _field(parent: Node, label: String, value: String) -> LineEdit:
	var h := _field_row(parent, label)
	var e := LineEdit.new()
	e.text = value
	e.max_length = 40
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(e)
	return e

func _open_create() -> void:
	_name_edit.text = "New World"
	_seed_edit.text = seed_hint
	_random_seed_pick = _random_seed()
	_variant = 0
	_planet_custom = false
	set_difficulty(Defs.Difficulty.CHILL)
	sandbox_start = "town"
	instant_build = true
	set_world_type("survival")
	_update_preview()
	_name_edit.grab_focus()
	_name_edit.select_all()

## The seed Create will use: the box (digits / text hash) or the random pick made when the page opened.
func form_seed() -> int:
	var t := _seed_edit.text.strip_edges()
	return _random_seed_pick if t == "" else seed_from_text(t)

func _seed_changed() -> void:
	_variant = 0
	_update_preview()

func _update_preview() -> void:
	var s := form_seed()
	_seed_note.text = ("Seed %d (random)" if _seed_edit.text.strip_edges() == "" else "Seed %d") % s
	if not _planet_custom:
		_planet_edit.text = Names.planet_name(s, _variant)

func reroll_planet() -> void:
	_variant += 1
	_planet_custom = false
	_update_preview()

func set_difficulty(i: int) -> void:
	_difficulty = i
	for j in _diff_buttons.size():
		_diff_buttons[j].set_pressed_no_signal(j == i)
	_diff_label.text = DIFF_TEXT[i]

func create_from_page() -> String:
	if store == null:
		return ""
	var s := form_seed()
	var planet := _planet_edit.text.strip_edges()
	if planet == "":
		planet = Names.planet_name(s, _variant)
	var meta: Dictionary = store.create_world(_name_edit.text, s, _difficulty, planet)
	if meta.is_empty():
		_seed_note.text = "Couldn't create the world folder."
		return ""
	if world_type == "sandbox":                  # lane sandbox: optional meta keys
		meta["world_type"] = "sandbox"
		meta["sandbox_start"] = sandbox_start
		meta["instant_build"] = instant_build
		store.save_meta(meta)
	new_world.emit(String(meta.id))
	return String(meta.id)

## Test hook: fill the Create New World form and press Create. planet "" = keep the generated one.
func create_from_form(name: String, seed_text: String, difficulty: int, planet: String = "", type: String = "survival",
		start: String = "town", instant: bool = true) -> String:
	show_page("create")
	_name_edit.text = name
	_seed_edit.text = seed_text
	_seed_changed()
	set_difficulty(difficulty)
	set_world_type(type)
	set_sandbox_start(start)
	set_instant_build(instant)
	if planet != "":
		_planet_edit.text = planet
		_planet_custom = true
	return create_from_page()

func planet_preview() -> String:
	return _planet_edit.text

# --- Rename / delete ---------------------------------------------------------------

func _page_rename() -> Control:
	var v := _panel("Rename World", 520)
	_rename_edit = LineEdit.new()
	_rename_edit.name = "RenameEdit"
	_rename_edit.max_length = 40
	_rename_edit.text_submitted.connect(func(t: String): rename_selected(t))
	v.add_child(_rename_edit)
	var r := _hrow(v)
	_button(r, "Save", func(): rename_selected(_rename_edit.text))
	_button(r, "Cancel", back)
	return _page_root(v)

## Test hook + Save: rename the selected world (display name only), back to the list.
func rename_selected(name: String) -> bool:
	var ok: bool = store != null and _selected != "" and store.rename_world(_selected, name)
	if ok and _page == "rename":
		show_page("worlds")
	return ok

func _page_delete() -> Control:
	var v := _panel("Delete World", 520)
	_delete_label = _label(v, "", 18)
	_delete_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_delete_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var r := _hrow(v)
	_button(r, "Delete", func(): delete_selected()).name = "ConfirmDelete"
	_button(r, "Cancel", back)
	return _page_root(v)

## Test hook + the confirm page's Delete: delete the selected world, back to the list.
func delete_selected() -> bool:
	var ok: bool = store != null and _selected != "" and store.delete_world(_selected)
	if ok:
		_selected = ""
		if _page == "delete":
			show_page("worlds")
	return ok

# --- Seeds ------------------------------------------------------------------------

static func _random_seed() -> int:
	var r := RandomNumberGenerator.new()
	r.randomize()
	return r.randi() & 0x7fffffff

## Digits = that seed; any other text = FNV-1a of it (stable across engine versions); empty = random.
static func seed_from_text(t: String) -> int:
	t = t.strip_edges()
	if t == "":
		return _random_seed()
	if t.is_valid_int():
		return t.to_int() & 0x7fffffff
	var h := 2166136261
	for b in t.to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xffffffff
	return h & 0x7fffffff

# --- Multiplayer: Join a Friend (lane lockstep) --------------------------------------------------------------------

var _join_code: LineEdit
var _join_name: LineEdit
var _join_label: Label

func _page_join() -> Control:
	var v := _panel("Join a Friend", 520)
	_join_name = _field(v, "Your name", Session.saved_name(""))
	_join_name.max_length = 16
	_join_code = _field(v, "Invite code", "")
	_join_code.max_length = 12
	_join_code.placeholder_text = "ABCD-1234"
	_join_code.text_submitted.connect(func(_t: String): _join_pressed())
	_join_label = _label(v, "Ask the host for the invite code on their screen.", 15)
	_join_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var r := _hrow(v)
	_button(r, "Join", _join_pressed)
	_button(r, "Back", back)
	return _page_root(v)

func _host_pressed() -> void:
	if _selected != "":
		host_world.emit(_selected)

func _join_pressed() -> void:
	join_world.emit(_join_code.text, _join_name.text)

## The session's progress / refusal line on the Join page.
func join_status(text: String) -> void:
	if _join_label != null and text != "":
		_join_label.text = text
