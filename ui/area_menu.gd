extends CanvasLayer
## Area menu (lane command-areas, 2026-12-05; DESIGN "Command mode"): right-click a work area (or its label) and
## this small parchment card opens at the cursor:
##   "<Kind> area" (with the kind's icon), "31 left  3 working" (+ "selected people only" for the selection's area),
##   Remove (Delete / Backspace too, lane qol-zones) | Pause / Resume, Change type (the four kinds with icons, the current one held down),
##   Assign selected (N) (off with nobody selected), Priority Low / Normal / High (standalone areas only).
## Owned by game/selection_layer.gd: it opens / closes it, feeds it set_state() and turns `chose(op, v)` into one
## Orders.cmd_edit through main.sim.enqueue (Remove / Pause / Assign then close it; Change type / Priority keep it
## open). Clicks on the card never reach the world (MOUSE_FILTER_STOP); Esc shuts it before anything else sees Esc;
## a click outside it, the area ending or the map / title opening shut it too (the selection layer).

signal chose(op: String, v)
signal closed

const GameTheme = preload("res://ui/game_theme.gd")
const AreaStyle = preload("res://game/area_style.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")

## QA V-5: the card never covers the menu bar (GameMenuBar.reserve_px at the bottom) nor the bottom HUD cluster over it,
## in art px from the screen's bottom centre: the recent-buildings strip (menu_bar: up to 269 .. 135 left of the
## centre, 2 rows), the health bar (survival_hud: 131 .. 6 left) and the pack bar (colony_hud: ~7 .. 130 right), all
## within ~77 art px of the bottom.
const CLUSTER_ART := Rect2(-272, -80, 408, 80)
const EDGE := 2                  # art px between the card and the screen edge / the bar / the cluster

var root: Control
var card: PanelContainer
var icon: TextureRect
var title: Label
var info: Label
var note: Label
var remove_button: Button
var pause_button: Button
var kind_buttons := {}           # kind -> Button (toggle look: the current kind is held down)
var assign_button: Button
var prio_box: Control            # the Priority label + row (standalone areas only)
var prio_buttons: Array = []     # Low, Normal, High
var kind := ""
var paused := false
var prio := 1
var _at := Vector2.ZERO          # where it opened (screen px)
var _state: Array = []           # the last set_state values (the card is rebuilt only when they change)

func _ready() -> void:
	layer = 7                     # above every HUD (colony HUD + selection panel 5, survival HUD 6); under the
	                              # full screens (8), the console (9) and the pause menu (10)
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _place())
	add_child(root)
	card = PanelContainer.new()
	card.theme_type_variation = &"GamePanel"
	card.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks on the card never reach the world
	root.add_child(card)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 2)
	card.add_child(col)
	var head := HBoxContainer.new()
	GameTheme.set_sep(head, 3)
	col.add_child(head)
	icon = TextureRect.new()
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(icon, Vector2(12, 12))
	head.add_child(icon)
	title = _label(head)
	title.theme_type_variation = &"PanelTitle"
	info = _label(col)
	note = _label(col)
	note.text = "selected people only"
	note.modulate = Color(1, 1, 1, 0.75)
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 2)
	col.add_child(row)
	remove_button = _button(row, "Remove", func(): chose.emit("area_remove", 0))
	remove_button.tooltip_text = "Remove this area (Delete or Backspace)"   # lane qol-zones
	pause_button = _button(row, "Pause", func(): chose.emit("area_pause", 0 if paused else 1))
	var tl := _label(col)
	tl.text = "Change type"
	tl.modulate = Color(1, 1, 1, 0.75)
	var grid := GridContainer.new()
	grid.columns = 2
	GameTheme.set_sep(grid, 2)
	col.add_child(grid)
	for k in AreaStyle.KINDS:
		var b := _button(grid, AreaStyle.name_of(k), _pick_kind.bind(k))
		b.icon = AreaStyle.icon(k)
		b.expand_icon = true
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		kind_buttons[k] = b
	assign_button = _button(col, "Assign selected", func(): chose.emit("area_assign", 0))
	var pb := VBoxContainer.new()
	GameTheme.set_sep(pb, 1)
	col.add_child(pb)
	prio_box = pb
	var pl := _label(pb)
	pl.text = "Priority"
	pl.modulate = Color(1, 1, 1, 0.75)
	var prow := HBoxContainer.new()
	GameTheme.set_sep(prow, 2)
	pb.add_child(prow)
	for i in AreaStyle.PRIO_NAMES.size():
		var b := _button(prow, AreaStyle.PRIO_NAMES[i], _pick_prio.bind(i))
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		prio_buttons.append(b)
	card.visible = false

func _label(parent: Node) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b

func is_open() -> bool:
	return card != null and card.visible

## Opens (or moves) the card at screen point `at`; the owner fills it with set_state() right after.
func open(at: Vector2) -> void:
	if card == null:
		return
	_at = at
	_state = []
	card.visible = true
	_place()

func close() -> void:
	if not is_open():
		return
	card.visible = false
	closed.emit()

## What the card shows. Rebuilt only when a value changed (the owner calls this a few times a second).
## left -1 = not counted yet; nsel = selected people who may be ordered.
func set_state(k: String, left: int, working: int, is_paused: bool, p: int, is_open_area: bool, nsel: int) -> void:
	var st := [k, left, working, is_paused, p, is_open_area, nsel]
	if st == _state or card == null:
		return
	_state = st
	kind = k
	paused = is_paused
	prio = p
	icon.texture = AreaStyle.icon(k)
	title.text = "%s area" % AreaStyle.name_of(k)
	var line := ("%d left" % left) if left >= 0 else "counting..."
	line += "  %d working" % working
	if is_paused:
		line += "  (paused)"
	info.text = line
	note.visible = not is_open_area
	pause_button.text = "Resume" if is_paused else "Pause"
	for kk in kind_buttons:
		kind_buttons[kk].set_pressed_no_signal(kk == k)
	assign_button.text = "Assign selected (%d)" % nsel
	assign_button.disabled = nsel <= 0
	prio_box.visible = is_open_area
	for i in prio_buttons.size():
		prio_buttons[i].set_pressed_no_signal(i == p)
	_place()

func _pick_kind(k: String) -> void:
	kind_buttons[k].set_pressed_no_signal(k == kind)   # the held-down one follows the area, not the click
	if k != kind:
		chose.emit("area_kind", k)

func _pick_prio(i: int) -> void:
	prio_buttons[i].set_pressed_no_signal(i == prio)
	if i != prio:
		chose.emit("area_prio", i)

## At the cursor (a little right / below it; flipped to the other side near an edge), kept on screen and clear of
## the menu bar and the HUD cluster over it (CLUSTER_ART): flipped above the cursor, else pushed up.
func _place() -> void:
	if card == null or not card.visible:
		return
	card.reset_size()
	var vp := root.get_viewport_rect().size
	var k := float(GameTheme.scale_for(vp))
	var sz := card.size
	var x := _at.x + 2.0 * k
	if x + sz.x > vp.x:
		x = _at.x - sz.x - 2.0 * k
	x = clampf(x, 0.0, maxf(0.0, vp.x - sz.x))
	var low := vp.y - GameMenuBar.reserve_px(vp) - EDGE * k          # the card's lowest bottom edge: above the bar
	var cl := Rect2(Vector2(vp.x * 0.5, vp.y) + CLUSTER_ART.position * k, CLUSTER_ART.size * k)
	if x < cl.end.x and x + sz.x > cl.position.x:
		low = minf(low, cl.position.y - EDGE * k)                  # over the cluster: above it
	var y := _at.y + 2.0 * k
	if y + sz.y > low:
		y = _at.y - sz.y - 2.0 * k
	var at := Vector2(x, clampf(y, 0.0, maxf(0.0, low - sz.y)))
	var keeps := _hud_keeps()
	if not keeps.is_empty():        # lane polish (10a): nor over the resource bar, the minimap / badge, the building panel
		var bar := GameMenuBar.reserve_px(vp)
		keeps.append(Rect2(0.0, vp.y - bar, vp.x, bar))
		keeps.append(cl)
		at = clear_spot(at, sz, keeps, vp, EDGE * k)
	card.position = at

## Lane polish (10a): main's colony HUD rects the card keeps off (resource bar, building panel, minimap, the
## speed / zoom badge's line), screen px; empty when there is no colony HUD (the tests' bare viewports).
func _hud_keeps() -> Array:
	var p := get_parent()
	var hc = p.get("hud_colony") if p != null else null
	if hc == null or not is_instance_valid(hc) or not hc.has_method("top_rect"):
		return []
	var out: Array = [hc.top_rect()]
	if hc.has_method("side_rects"):
		out.append_array(hc.side_rects())
	if hc.has_method("badge_rects"):
		out.append_array(hc.badge_rects())
	return out

## The nearest spot to `p` (summed x + y move) where a card of size `sz` stays on the `view` and clear of every
## rect in `keeps` grown by `e`: candidates are p's own x / y and each rect's sides. None = p unchanged. Runs on
## open / a state change only (a few dozen rect tests).
static func clear_spot(p: Vector2, sz: Vector2, keeps: Array, view: Vector2, e: float) -> Vector2:
	var gs: Array = []
	for r: Rect2 in keeps:
		if r.has_area():
			gs.append(r.grow(e))
	if not _hits(Rect2(p, sz), gs):
		return p
	var xs: Array = [p.x]
	var ys: Array = [p.y]
	for g: Rect2 in gs:
		xs.append_array([g.position.x - sz.x, g.end.x])
		ys.append_array([g.position.y - sz.y, g.end.y])
	var best := p
	var best_d := INF
	for cx: float in xs:
		if cx < 0.0 or cx + sz.x > view.x:
			continue
		for cy: float in ys:
			var d := absf(cx - p.x) + absf(cy - p.y)
			if cy < 0.0 or cy + sz.y > view.y or d >= best_d:
				continue
			if not _hits(Rect2(cx, cy, sz.x, sz.y), gs):
				best = Vector2(cx, cy)
				best_d = d
	return best

static func _hits(r: Rect2, gs: Array) -> bool:
	for g: Rect2 in gs:
		if r.intersects(g):
			return true
	return false

## Esc shuts the menu first (before main's own Esc chain sees it). Lane qol-zones: Delete / Backspace = Remove (the
## area whose menu is open is the "selected" one, drawn filled); not while a text box (console, a dialog) has focus.
func _input(e: InputEvent) -> void:
	if not is_open() or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	if e.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
	elif e.physical_keycode == KEY_DELETE or e.physical_keycode == KEY_BACKSPACE:
		if get_viewport().gui_get_focus_owner() != null:
			return
		get_viewport().set_input_as_handled()
		chose.emit("area_remove", 0)
