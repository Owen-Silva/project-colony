extends CanvasLayer
## Screen-space UI: F3 debug overlay, status line (speed/pause/toasts) and the Esc pause menu
## (Resume / Options / Save & Quit to Title) with the planet's name and a controls reference.
## Pausing the sim while the menu is open is main.gd's job (it owns the commands).

signal quit_to_title
signal resume_pressed

const SettingsRes = preload("res://ui/settings.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const OPTIONS_PATH := "res://ui/options_panel.gd"

var settings
var prefs                        # ui/ui_prefs.gd (title-screen pick), set by main
var root: Control
var debug_label: Label
var status_label: Label
var panel: PanelContainer        # the pause menu
var options: Control             # ui/options_panel.gd (null if missing)
var planet_label: Label
var _resume: Button
var _toast := ""
var _clock_hud                     # ui/survival_hud.gd (found by card_rect()), for the toast
var _toast_until := 0
var toast_box: PanelContainer    # the toast ("Saved", "Loaded"...): a parchment bubble under the resource bar
var _toast_label: Label
var _colony_hud                  # sibling ui/colony_hud.gd (found under the same parent): its bars' rects
var _screen_nodes: Array = []    # siblings with a `root` + `panel` (full-screen windows), rescanned on child-count change
var _screen_scan := -1
const TOAST_WAIT_MS := 1500      # a toast held back by a window that fills the screen shows this long after it closes

func _ready() -> void:
	layer = 10
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	add_child(root)
	debug_label = _label(Vector2.ZERO)
	debug_label.visible = false
	status_label = _label(Vector2.ZERO)
	status_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_build_menu()
	_build_toast()
	_layout()
	if ResourceLoader.exists(OPTIONS_PATH):
		options = load(OPTIONS_PATH).new()
		options.visible = false
		root.add_child(options)
		options.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
		options.grow_horizontal = Control.GROW_DIRECTION_BOTH
		options.grow_vertical = Control.GROW_DIRECTION_BOTH
		if options.has_signal("closed"):
			options.closed.connect(close_options)

## Code-placed labels, in art px (re-run when the window's ui scale changes).
func _layout() -> void:
	var k := GameTheme.ui_scale
	debug_label.position = Vector2(4, 85) * k      # below the clock card
	var right := -4.0 * k if _status_right < 0.0 else _status_right - root.size.x
	status_label.offset_left = right                # anchored top-right, grows left from here
	status_label.offset_right = right
	var top := 3.0 * k if _status_below < 0.0 else _status_below + 2.0 * k
	status_label.offset_top = top
	status_label.offset_bottom = top
	_place_menu()
	_place_toast()

## The badge sits under a top-right box (main's minimap: its bottom edge in px), or at the top when y < 0.
## At 1080p the minimap is 36 px from the top and the 3x badge text is taller than that: they overlapped.
var _status_below := -1.0
func set_status_below(y: float) -> void:
	if y == _status_below:
		return
	_status_below = y
	_layout()

## While the building panel is open the badge right-aligns to x (the panel's left edge minus a gap, so it never
## draws inside the panel; toasts keep showing there); x < 0 = back at the right edge. Acts on change only.
var _status_right := -1.0
func set_status_right(x: float) -> void:
	if x == _status_right:
		return
	_status_right = x
	_layout()

## The badge is on layer 10, above the full screens (layer 8: inventory, storage, overview, tech), so it hides while a
## reason is on: "f1" (main), one per open screen (main hooks each screen root's visibility_changed). Acts on change only.
var _status_off := {}
func status_off(reason: String, off: bool) -> void:
	if off == _status_off.has(reason):
		return
	if off:
		_status_off[reason] = true
	else:
		_status_off.erase(reason)
	status_label.visible = _status_off.is_empty()

func _label(pos: Vector2) -> Label:
	var l := Label.new()
	l.theme_type_variation = &"HudLabel"        # reads over the world
	l.position = pos
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	GameTheme.set_min(b, (Vector2(260, 40)) / 2.0)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _build_menu() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	root.add_child(panel)
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 11)
	panel.add_child(h)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 5)
	h.add_child(v)
	var title := Label.new()
	title.text = "Paused"
	title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(title, 2)
	v.add_child(title)
	planet_label = Label.new()
	GameTheme.set_font(planet_label, 1)
	v.add_child(planet_label)
	_resume = _button(v, "Resume", func(): resume_pressed.emit())
	_button(v, "Options", open_options)
	_button(v, "Save & Quit to Title", func():
		panel.visible = false
		quit_to_title.emit())
	# The controls list in two columns (QA run 1 V-18: one 26-line column made the panel ~275 art px tall, so at
	# 720p it covered the resource bar's third row; two columns halve that and it fits between the bars).
	var lines := ("Controls\n" + SurvivalHud.HELP_TEXT.replace("   ", "\n")).split("\n")
	var half := ceili(lines.size() / 2.0)
	for part in [lines.slice(0, half), lines.slice(half)]:
		var keys := Label.new()
		keys.text = "\n".join(part)
		GameTheme.set_font(keys, 1)
		keys.modulate = Color(1, 1, 1, 0.8)
		h.add_child(keys)
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)

## The pause menu / options panel: centred, but below the resource bar and above the bottom cluster (menu bar,
## pack box, health bar) when the centre would overlap them (the 3-row sandbox resource bar reached the centred
## panel). If the space between is too small it keeps clear of the menu bar first.
func _place_menu() -> void:
	if panel == null:
		return
	var view := _view()
	var k := GameTheme.ui_scale
	var lim := _bars()
	for p: Control in [panel, options]:
		if p == null or not p.visible:
			continue
		var sz := p.get_combined_minimum_size()
		var y := floorf((view.y - sz.y) * 0.5)
		var top: float = lim.x + 3 * k
		var bottom: float = lim.y - 3 * k
		if y < top:
			y = top
		if y + sz.y > bottom:
			y = bottom - sz.y
		if y < top and lim.z >= 0.0:            # no room between the clusters: keep the menu bar itself clear
			y = minf(top, lim.z - 3 * k - sz.y)
		p.set_anchors_preset(Control.PRESET_TOP_LEFT)
		p.position = Vector2(floorf((view.x - sz.x) * 0.5), maxf(y, 0.0))
		p.size = sz

func _view() -> Vector2:
	if root != null and root.size.y > 0.0:
		return root.size
	return get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(1280, 720)

## (bottom of the top HUD row, top of the bottom cluster, top of the menu bar or -1) in screen px, from the
## sibling colony HUD (main's child like this one; looked up once).
func _bars() -> Vector3:
	var view := _view()
	var out := Vector3(0.0, view.y, -1.0)
	if _colony_hud == null or not is_instance_valid(_colony_hud):
		_colony_hud = null
		var par := get_parent()
		if par != null:
			for c in par.get_children():
				if c != self and c.has_method("top_rect") and c.has_method("bottom_rect"):
					_colony_hud = c
					break
	if _colony_hud != null:
		var t: Rect2 = _colony_hud.top_rect()
		if t.has_area():
			out.x = t.end.y
		var b: Rect2 = _colony_hud.bottom_rect()
		if b.has_area():
			out.y = b.position.y
		var mb: Rect2 = _colony_hud.menu_bar_rect()
		if mb.has_area():
			out.z = mb.position.y
	return out

func menu_open() -> bool:
	return panel.visible or (options != null and options.visible)

func open_menu(planet: String = "") -> void:
	planet_label.text = ("Planet " + planet) if planet != "" else ""
	planet_label.visible = planet != ""
	panel.visible = true
	_place_menu()
	_resume.grab_focus()

func close_menu() -> void:
	panel.visible = false
	if options != null:
		options.visible = false

## Esc inside the menu: options -> the menu, the menu -> closed. Returns true if it closed the menu.
func back() -> bool:
	if options != null and options.visible:
		close_options()
		return false
	close_menu()
	return true

## Old name kept for scripts/tests: Esc opens, Esc again closes.
func toggle_panel() -> void:
	if menu_open():
		close_menu()
	else:
		open_menu()

func open_options() -> void:
	if options == null:
		toast("Options are not available")
		return
	options.settings = settings
	if "prefs" in options:
		options.prefs = prefs
	panel.visible = false
	options.visible = true
	if options.has_method("open"):
		options.open()
	_place_menu()

func close_options() -> void:
	if options != null:
		options.visible = false
	panel.visible = true
	_place_menu()
	_resume.grab_focus()

## QA run 1 V-13: the toast was a second line of the top-right badge, a tiny white word over the world. Now it is
## a parchment bubble (the hint bubble's GameTooltip style, pixel font) centred under the resource bar.
func _build_toast() -> void:
	toast_box = PanelContainer.new()
	toast_box.name = "Toast"
	toast_box.theme_type_variation = &"GameTooltip"
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast_box.visible = false
	root.add_child(toast_box)
	_toast_label = Label.new()
	GameTheme.set_font(_toast_label, 1)
	_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_box.add_child(_toast_label)

func _place_toast() -> void:
	if toast_box == null or not toast_box.visible:
		return
	var k := GameTheme.ui_scale
	var view := _view()
	var sz := toast_box.get_combined_minimum_size()
	toast_box.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var pos := Vector2(floorf((view.x - sz.x) * 0.5), maxf(_bars().x, 0.0) + 4 * k)
	# v0.1.5: a wide toast (two done alerts) reached left over the clock card's last line: drop it under the card.
	# lane charter2: nor over a right-docked panel (the building panel's title, the minimap): first slide left of
	# it, then under the card and left of it, else under everything. Runs on placement only (a few rect tests).
	var card := _clock_card_rect()
	var keep_off: Array = [card.grow(2 * k)] if card.has_area() else []
	var side: Array = _colony_hud.side_rects() if _colony_hud != null and _colony_hud.has_method("side_rects") else []
	var left_of := view.x
	var below := pos.y
	for r: Rect2 in side:
		keep_off.append(r.grow(2 * k))
		left_of = minf(left_of, r.position.x - 4 * k)
		below = maxf(below, r.end.y + 4 * k)
	if card.has_area():
		below = maxf(below, card.end.y + 4 * k)
	var under_card := card.end.y + 4 * k if card.has_area() else pos.y
	var slid := maxf(4 * k, minf(pos.x, left_of - sz.x))
	var screens := open_screen_rects()
	if screens.is_empty():
		pos = _toast_spot([pos, Vector2(slid, pos.y), Vector2(pos.x, under_card), Vector2(slid, under_card)], sz,
			keep_off, Vector2(pos.x, below))
	else:
		pos = _toast_below_screens(screens, sz, keep_off, view, k)
		if pos.x < 0.0:                  # no free spot round the window: the toast waits until it closes
			toast_box.visible = false
			_toast_until = maxi(_toast_until, Time.get_ticks_msec() + TOAST_WAIT_MS)
			return
	toast_box.position = pos
	toast_box.size = sz

## lane cit-ui2: a full-screen window (Government, People, Economy, Trade, Tech, Build, Storage, Overview...) is open:
## the toast never covers it (it sat on Government's tab row). ONE rule for all of them: the toast goes into the
## strip under the window, centred between the window and the menu bar when it fits there, else beside the bar
## (left, then right), else above the window. No free spot (a window filling the screen) = Vector2(-1, -1): the toast
## waits hidden and shows for TOAST_WAIT_MS once the window closes.
func _toast_below_screens(screens: Array, sz: Vector2, keep_off: Array, view: Vector2, k: float) -> Vector2:
	var keep: Array = keep_off.duplicate()
	var low := 0.0
	var high := view.y
	for r: Rect2 in screens:
		keep.append(r.grow(2 * k))
		low = maxf(low, r.end.y)
		high = minf(high, r.position.y)
	var bar := Rect2()
	if _colony_hud != null and is_instance_valid(_colony_hud):
		bar = _colony_hud.menu_bar_rect()
		for r: Rect2 in [_colony_hud.bottom_rect(), _colony_hud.top_rect()]:
			if r.has_area():
				keep.append(r.grow(2 * k))
	var floor_y := view.y
	if bar.has_area():
		keep.append(bar.grow(2 * k))
		floor_y = bar.position.y
	var cx := floorf((view.x - sz.x) * 0.5)
	var spots: Array = [Vector2(cx, floorf(low + (floor_y - low - sz.y) * 0.5))]
	if bar.has_area():
		var by := floorf(bar.get_center().y - sz.y * 0.5)
		spots.append(_slide(Vector2(bar.position.x - 6 * k - sz.x, by), sz, keep, -1.0, 6 * k))
		spots.append(_slide(Vector2(bar.end.x + 6 * k, by), sz, keep, 1.0, 6 * k))
	spots.append(Vector2(cx, high - 4 * k - sz.y))
	var fits: Array = []
	for p: Vector2 in spots:
		if p.x >= 0.0 and p.y >= 0.0 and p.x + sz.x <= view.x and p.y + sz.y <= view.y:
			fits.append(p)
	return _toast_spot(fits, sz, keep, Vector2(-1, -1))

## Slide a `sz` toast at `p` sideways (dir -1 = left, 1 = right) past whatever of `keep` it hits (the health/pack
## row, the recent strip beside the bar...), a few hops at most; the caller drops it if it ends off screen.
static func _slide(p: Vector2, sz: Vector2, keep: Array, dir: float, gap: float) -> Vector2:
	for hop in 4:
		var hit := false
		for o: Rect2 in keep:
			if Rect2(p, sz).intersects(o):
				p.x = (o.position.x - gap - sz.x) if dir < 0.0 else (o.end.x + gap)
				hit = true
				break
		if not hit:
			break
	return p

## Screen rects of the panels of the full-screen windows open now: any sibling (main's child, like this HUD) with a
## visible click-stopping `root` Control and a visible `panel` Control (the colony HUD's root lets clicks through).
func open_screen_rects() -> Array:
	var out: Array = []
	var par := get_parent()
	if par == null:
		return out
	if par.get_child_count() != _screen_scan:
		_screen_scan = par.get_child_count()
		_screen_nodes.clear()
		for c in par.get_children():
			if c != self and c.get("root") is Control and c.get("panel") is Control:
				_screen_nodes.append(c)
	for c in _screen_nodes:
		if not is_instance_valid(c):
			_screen_scan = -1                # a freed window (world swap): rescan next time
			continue
		var r: Control = c.get("root")
		var p: Control = c.get("panel")
		if r != null and p != null and r.mouse_filter == Control.MOUSE_FILTER_STOP and r.is_visible_in_tree() \
				and p.is_visible_in_tree():
			out.append(p.get_global_rect())
	return out

## The first of `spots` where a `sz` toast covers none of `keep_off`, else `fallback`.
static func _toast_spot(spots: Array, sz: Vector2, keep_off: Array, fallback: Vector2) -> Vector2:
	for p: Vector2 in spots:
		var r := Rect2(p, sz)
		var clear := true
		for o: Rect2 in keep_off:
			if r.intersects(o):
				clear = false
				break
		if clear:
			return p
	return fallback

## The survival HUD's clock card (a sibling with card_rect()), empty if none / hidden.
func _clock_card_rect() -> Rect2:
	if _clock_hud == null or not is_instance_valid(_clock_hud):
		_clock_hud = null
		var par := get_parent()
		if par != null:
			for c in par.get_children():
				if c != self and c.has_method("card_rect"):
					_clock_hud = c
					break
	return _clock_hud.card_rect() if _clock_hud != null else Rect2()

func toast(msg: String) -> void:
	_toast = msg
	_toast_until = Time.get_ticks_msec() + 2500
	_toast_label.text = msg
	toast_box.visible = not _status_off.has("f1")
	_place_toast()

func set_status(speed_text: String) -> void:
	status_label.text = speed_text
	var on := Time.get_ticks_msec() < _toast_until and not _status_off.has("f1")
	if toast_box.visible != on:
		toast_box.visible = on
	if on:
		_place_toast()                  # follows the resource bar (it grows a row as goods appear)
