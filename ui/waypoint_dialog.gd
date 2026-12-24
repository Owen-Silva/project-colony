extends CanvasLayer
## Waypoint dialog (lane mapfog): "New waypoint" / "Edit waypoint". Name box (focused, text selected),
## a row of colour swatches (Explore.WP_COLORS, the picked one ringed), the tile and the distance from
## the hero, Save (Enter) / Cancel (Esc); edit mode adds Hide/Show and Delete (asks once: "Delete?" Yes).
## Sends the waypoint commands itself (sim.enqueue). Opened by main (B) and the map view (right click).
## lane qol-wp: with Surveying researched an X / Y row (number boxes) picks the tile: a new waypoint goes there,
## an edit moves it (x wraps, y clamps). The built-in Home marker (auto "home") has no Delete and fixed X / Y
## (it follows the town hall). Every other waypoint, "Last knocked out" included, can be deleted.

signal closed

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Explore = preload("res://sim/explore.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const MeView = preload("res://game/me_view.gd")

var root: Control
var panel: PanelContainer
var title: Label
var edit: LineEdit
var info: Label
var swatches: Array = []      # Button per colour (drawn by _draw_swatch)
var save_btn: Button
var cancel_btn: Button
var hide_btn: Button
var delete_btn: Button
var confirm_label: Label      # "Delete?" (shown while the Delete button is armed)
var xy_row: HBoxContainer     # lane qol-wp: "X [   ] Y [   ]" (Surveying only)
var x_edit: LineEdit
var y_edit: LineEdit

var sim = null
var me := -1                  # MP-VIEW: my pid (main._push_me); my waypoints = MY explore in a shared world
                              # -1 = not pushed (a dialog outside main): MP-UI's Contract.me(sim)
var wp_id := 0                # 0 = a new waypoint
var tile := Vector2i.ZERO
var color := 0
var _open := false
var _armed := false           # Delete pressed once
var _open_frame := -1
var _named := Callable()      # SPACE: only a name is asked for (open_name): Save hands it over

func _init() -> void:
	layer = 12                 # above the map (3), the HUD (5, 6), the screens (8, 9) and the menu (10)
	root = Control.new()
	root.name = "WaypointDialog"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks never reach the world or the map
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.35)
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
	title = _label(top, "New waypoint", 2)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_label(top, "Enter save   Esc cancel", 1).modulate = Color(1, 1, 1, 0.6)

	edit = LineEdit.new()
	edit.name = "Name"
	edit.max_length = Explore.WP_NAME_MAX
	edit.placeholder_text = "Name"
	GameTheme.set_font(edit, 1)
	GameTheme.set_min(edit, Vector2(270, 0))
	edit.text_submitted.connect(func(_t): save())
	edit.gui_input.connect(_on_edit_input)
	edit.draw.connect(_draw_sel_lead)     # fix-map-opts: keeps the first letter's left stroke off the dark box edge
	col.add_child(edit)

	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 3)
	col.add_child(row)
	for i in Explore.WP_COLORS.size():
		var b := Button.new()
		b.name = "Color%d" % i
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = "#" + Explore.WP_COLORS[i]
		GameTheme.set_min(b, Vector2(16, 16))
		var idx := i
		b.pressed.connect(func(): pick_color(idx))
		b.draw.connect(_draw_swatch.bind(b, idx))
		row.add_child(b)
		swatches.append(b)

	xy_row = HBoxContainer.new()            # lane qol-wp: coordinates (shown once Surveying is researched)
	xy_row.name = "Coords"
	GameTheme.set_sep(xy_row, 4)
	col.add_child(xy_row)
	_label(xy_row, "X", 1)
	x_edit = _num_box(xy_row, "X")
	_label(xy_row, "Y", 1)
	y_edit = _num_box(xy_row, "Y")
	xy_row.visible = false

	info = _label(col, "", 1)
	info.modulate = Color(1, 1, 1, 0.85)

	var btns := HBoxContainer.new()
	GameTheme.set_sep(btns, 4)
	col.add_child(btns)
	hide_btn = _button(btns, "Hide")
	hide_btn.name = "Hide"
	hide_btn.pressed.connect(toggle_hidden)
	confirm_label = _label(btns, "Delete?", 1)
	confirm_label.add_theme_color_override("font_color", Color("b8322a"))
	delete_btn = _button(btns, "Delete")
	delete_btn.name = "Delete"
	delete_btn.pressed.connect(press_delete)
	var gap2 := Control.new()
	gap2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btns.add_child(gap2)
	cancel_btn = _button(btns, "Cancel")
	cancel_btn.name = "Cancel"
	cancel_btn.pressed.connect(close)
	save_btn = _button(btns, "Save")
	save_btn.name = "Save"
	save_btn.pressed.connect(save)
	root.visible = false

# --- Public API ------------------------------------------------------------------------

## A new waypoint at tile (x, y): name prefilled "Waypoint N", the next colour in turn.
## MP-VIEW: my explore (waypoints) in a shared world; N = 1 (or a stand-in sim): the sim's explore, as before.
func _ex(s):
	var ps = s.get(&"players")
	return MeView.explore(s, _me(s)) if ps != null and ps.size() > 1 else s.explore

## MY pid in `s`: the pushed `me`, else Contract.me(s) (both are net.my_pid in a live session; 0 in single player).
func _me(s) -> int:
	return me if me >= 0 else Contract.me(s)

func open_new(p_sim, x: int, y: int) -> void:
	sim = p_sim
	wp_id = 0
	tile = Vector2i(posmod(x, Defs.WORLD_W), clampi(y, 0, Defs.WORLD_H - 1))
	var ex = _ex(sim)
	color = posmod(int(ex.wp_next) - 1, Explore.WP_COLORS.size())
	_show("New waypoint", default_name(ex))   # lane qol-wp: numbered by the player's own waypoints

## Edit waypoint `id` (does nothing if it is gone).
func open_edit(p_sim, id: int) -> void:
	var w: Dictionary = _ex(p_sim).waypoint(id)
	if w.is_empty():
		return
	sim = p_sim
	wp_id = id
	tile = Vector2i(int(w.x), int(w.y))
	color = int(w.color)
	_show("Edit waypoint", String(w.name))

## SPACE: the same window with nothing but the name box (a ship's name). `named` gets what was typed.
func open_name(p_sim, heading: String, nm: String, longest: int, named: Callable) -> void:
	sim = p_sim
	wp_id = 0
	_show(heading, nm)
	_named = named
	edit.max_length = longest
	swatches[0].get_parent().visible = false
	xy_row.visible = false
	info.visible = false

func close() -> void:
	if not _open:
		return
	_open = false
	_armed = false
	root.visible = false
	var f: Control = root.get_viewport().gui_get_focus_owner() if root.is_inside_tree() else null
	if f != null and root.is_ancestor_of(f):
		f.release_focus()
	closed.emit()

func is_open() -> bool:
	return _open

## Save (Enter): add or edit with the typed name and the picked colour, then close.
func save() -> void:
	if not _open or sim == null:
		return
	var nm := Explore.clean_name(edit.text)
	if _named.is_valid():
		_named.call(nm)
		close()
		return
	var at := typed_tile()                    # lane qol-wp: X / Y boxes (= tile when not shown)
	if wp_id == 0:
		sim.enqueue(Commands.waypoint_add(sim.tick, at.x, at.y, nm, color))
	else:
		var w: Dictionary = _ex(sim).waypoint(wp_id)
		var moved: bool = not w.is_empty() and (at.x != int(w.x) or at.y != int(w.y)) and w.auto != "home"
		if not w.is_empty() and (nm != "" and nm != String(w.name) or color != int(w.color) or moved):
			sim.enqueue(Commands.waypoint_edit(sim.tick, wp_id, nm if nm != "" else String(w.name), color, at if moved else null))
	close()

## lane qol-wp: the tile the X / Y boxes say (x wrapped, y clamped; a blank or bad box keeps that part of
## `tile`). Without Surveying (row hidden) = tile.
func typed_tile() -> Vector2i:
	if not xy_row.visible:
		return tile
	var t := tile
	var xs := x_edit.text.strip_edges()
	var ys := y_edit.text.strip_edges()
	if xs.is_valid_int():
		t.x = posmod(xs.to_int(), Defs.WORLD_W)
	if ys.is_valid_int():
		t.y = clampi(ys.to_int(), 0, Defs.WORLD_H - 1)
	return t

## The "Waypoint N" prefill: N = the player's own waypoints + 1 (Home and "Last knocked out" left out, so a new
## game's first one is "Waypoint 1"), stepped past any name already taken.
static func default_name(ex) -> String:
	var n := 1
	var names := {}
	for w in ex.waypoints:
		names[String(w.name)] = true
		if String(w.auto) == "":
			n += 1
	while names.has("Waypoint %d" % n):
		n += 1
	return "Waypoint %d" % n

## Hide / Show (edit mode): keeps any name or colour change, then closes.
func toggle_hidden() -> void:
	if not _open or wp_id == 0:
		return
	var w: Dictionary = _ex(sim).waypoint(wp_id)
	if w.is_empty():
		close()
		return
	var nm := Explore.clean_name(edit.text)
	if nm != "" and nm != String(w.name) or color != int(w.color):
		sim.enqueue(Commands.waypoint_edit(sim.tick, wp_id, nm if nm != "" else String(w.name), color))
	sim.enqueue(Commands.waypoint_hide(sim.tick, wp_id, not bool(w.hidden)))
	close()

## Delete (edit mode): the first press asks ("Delete?" + Yes), the second deletes.
func press_delete() -> void:
	if not _open or wp_id == 0:
		return
	if not _armed:
		_armed = true
		_refresh_delete()
		return
	sim.enqueue(Commands.waypoint_delete(sim.tick, wp_id))
	close()

func pick_color(i: int) -> void:
	color = posmod(i, Explore.WP_COLORS.size())
	_armed = false
	_refresh_delete()
	for b in swatches:
		(b as Button).queue_redraw()

## Keys that reach main while the dialog is open (the name box not focused): Enter saves.
func key(k: Key) -> bool:
	if k == KEY_ENTER or k == KEY_KP_ENTER:
		save()
	return true            # every other key is swallowed while the dialog is up

# --- Internals -------------------------------------------------------------------------

func _show(heading: String, nm: String) -> void:
	_open = true
	_armed = false
	_open_frame = Engine.get_process_frames()
	title.text = heading
	_named = Callable()
	edit.max_length = Explore.WP_NAME_MAX
	swatches[0].get_parent().visible = true
	info.visible = true
	edit.text = nm
	var w: Dictionary = _ex(sim).waypoint(wp_id) if wp_id != 0 else {}
	var home: bool = w.get("auto", "") == "home"
	hide_btn.visible = wp_id != 0
	delete_btn.visible = wp_id != 0 and not home     # lane qol-wp: Home can be hidden, never deleted
	var ps = sim.get(&"players")                     # MP-VIEW: MY Surveying in a shared world
	xy_row.visible = Explore.coords_on(sim, _me(sim)) if ps != null and ps.size() > 1 else Explore.coords_on(sim)   # lane qol-wp: Surveying
	x_edit.text = str(tile.x)
	y_edit.text = str(tile.y)
	x_edit.editable = not home                       # Home follows the town hall
	y_edit.editable = not home
	hide_btn.text = "Show" if bool(w.get("hidden", false)) else "Hide"
	_refresh_delete()
	info.text = info_text(sim, tile, _me(sim))
	_drop_tooltips()       # fix-map-opts K-4: a lingering bar tooltip would take the first Esc
	root.visible = true
	for b in swatches:
		(b as Button).queue_redraw()
	if edit.is_inside_tree():
		edit.grab_focus()
		if edit.has_method("edit"):
			edit.edit()
		edit.select_all()
		edit.caret_column = edit.text.length()

func _refresh_delete() -> void:
	confirm_label.visible = _armed
	delete_btn.text = "Yes" if _armed else "Delete"

## "Tile 1234, 567   128 t away" (shortest way round the wrap).
## MP-VIEW: `p_me` = my pid (< 0: Contract.me); the distance is from MY hero in a shared world (N = 1: sim.hero_x /
## hero_y, as before).
static func info_text(p_sim, t: Vector2i, p_me: int = -1) -> String:
	var ps = p_sim.get(&"players")
	var mp: bool = ps != null and ps.size() > 1
	var pid: int = (p_me if p_me >= 0 else Contract.me(p_sim)) if mp else 0
	var hx: float = float(MeView.hero_x(p_sim, pid) if mp else p_sim.hero_x) / Defs.SUB
	var hy: float = float(MeView.hero_y(p_sim, pid) if mp else p_sim.hero_y) / Defs.SUB
	if MeView.eye.x >= 0:   # SPACE: my hero is on another planet: from where I look
		hx = MeView.eye.x + 0.5
		hy = MeView.eye.y + 0.5
	var d := Explore.wp_offset(hx, hy, {"x": t.x, "y": t.y}).length()
	return "Tile %d, %d   %d t away" % [t.x, t.y, roundi(d)]

## fix-map-opts K-4: hide any tooltip still showing (e.g. "Command mode (2)" from a bar click). An open tooltip popup
## takes the next key as ui_cancel and hides itself, so the dialog's "Esc cancel" needed a second Esc. Hidden, never
## freed: the viewport still holds the popup and frees it itself on the next mouse move. Runs once per open, not per frame.
func _drop_tooltips() -> void:
	if not root.is_inside_tree():
		return
	var todo: Array[Node] = [root.get_tree().root]
	while not todo.is_empty():
		var n: Node = todo.pop_back()
		var pp := n as PopupPanel
		if pp != null and pp.visible and pp.theme_type_variation == &"TooltipPanel":
			pp.hide()
			continue
		todo.append_array(n.get_children(true))

## fix-map-opts K-4 backstop: Esc closes the dialog before any other _input handler or a focused box sees it.
func _input(ev: InputEvent) -> void:
	if not _open:
		return
	var k := ev as InputEventKey
	if k != null and k.pressed and not k.echo and k.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

## fix-map-opts: the name box opens with its text selected. The brass highlight starts exactly on the first glyph's
## ink, so a W's left stroke (dark) merged into the dark box and read as "Naypoint". Extend the highlight one art px
## to the left whenever the selection starts at column 0 and the text is not scrolled.
func _draw_sel_lead() -> void:
	if not edit.has_focus() or not edit.has_selection() or edit.get_selection_from_column() != 0 \
			or edit.get_scroll_offset() > 0.0:
		return
	var sb := edit.get_theme_stylebox(&"normal")     # the focus ring is drawn over it; margins come from normal
	var font := edit.get_theme_font(&"font")
	if sb == null or font == null:
		return
	var s := float(GameTheme.ui_scale)
	var th := font.get_height(edit.get_theme_font_size(&"font_size"))
	var area := edit.size.y - sb.get_minimum_size().y
	var y := sb.get_offset().y + floorf((area - th) * 0.5)
	var x := sb.get_margin(SIDE_LEFT)
	edit.draw_rect(Rect2(x - s, y, s, th), edit.get_theme_color(&"selection_color"))

func _on_edit_input(ev: InputEvent) -> void:
	var k := ev as InputEventKey
	if k == null or not k.pressed:
		return
	if Engine.get_process_frames() == _open_frame and not k.echo and k.physical_keycode == KEY_B:
		edit.accept_event()            # the B that opened the dialog never types itself
		return
	if k.physical_keycode == KEY_ESCAPE:
		edit.accept_event()
		close()

func _draw_swatch(b: Button, i: int) -> void:
	var s := float(GameTheme.ui_scale)
	var r := Rect2(Vector2.ZERO, b.size).grow(-s)
	if i == color:
		b.draw_rect(Rect2(Vector2.ZERO, b.size), GameTheme.PAPER)
		b.draw_rect(r, P.INK)
		r = r.grow(-s)
	else:
		b.draw_rect(r.grow(-s), P.INK)
		r = r.grow(-2.0 * s)
	b.draw_rect(r, Color(Explore.WP_COLORS[i]))
	b.draw_rect(Rect2(r.position, Vector2(r.size.x, s)), Color(Explore.WP_COLORS[i]).lightened(0.3))

func _num_box(parent: Control, nm: String) -> LineEdit:
	var b := LineEdit.new()
	b.name = nm
	b.max_length = 7
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(52, 0))
	b.text_submitted.connect(func(_t): save())
	b.gui_input.connect(_on_num_input.bind(b))
	parent.add_child(b)
	return b

## The X / Y boxes: Esc cancels (like the name box), only digits and a leading minus get typed.
func _on_num_input(ev: InputEvent, b: LineEdit) -> void:
	var k := ev as InputEventKey
	if k == null or not k.pressed:
		return
	if k.physical_keycode == KEY_ESCAPE:
		b.accept_event()
		close()
		return
	var u := k.unicode
	if u >= 32 and not (u >= 48 and u <= 57) and u != 45:
		b.accept_event()

func _label(parent: Control, text: String, k: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, k)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l

func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(44, 17))
	parent.add_child(b)
	return b
