extends CanvasLayer
## v021-mp-menu: a small yes / no question over everything (the title and the world): "<World> is still running as
## a server" [Stop it] [Keep it running] when the game quits while a server it started runs, and "N players are in
## this world..." [Save & Quit] [Cancel] before the host closes a world others play in. main owns one (MpConfirm);
## ask() shows it; a button hides it and calls that answer's Callable (Esc only closes it: never an answer).

const GameTheme = preload("res://ui/game_theme.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")

const BTN_ART := Vector2(110, 22)
const TOUCH_PX := 24.0             # a finger needs this much: at scale 1 (a phone) 22 art px is 22 px

var panel: PanelContainer
var title_label: Label
var body_label: Label
var yes_btn: Button
var no_btn: Button
var _dim: ColorRect
var _on_yes: Callable
var _on_no: Callable
var _on_esc: Callable

func _init() -> void:
	name = "MpConfirm"
	layer = 125                                # over the title, the HUD, its pause menu and the updater
	visible = false

func _ready() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.45)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP   # nothing under the question takes a click
	add_child(_dim)
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(cc)
	panel = PanelContainer.new()
	panel.name = "MpConfirmPanel"
	panel.theme_type_variation = &"GamePanel"
	cc.add_child(panel)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 18)
	panel.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	m.add_child(v)
	title_label = Label.new()
	title_label.name = "MpConfirmTitle"
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_font(title_label, 2)
	v.add_child(title_label)
	body_label = Label.new()
	body_label.name = "MpConfirmBody"
	body_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_font(body_label, 1)
	v.add_child(body_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	yes_btn = _btn(row, "MpConfirmYes", func(): _answer(true))
	no_btn = _btn(row, "MpConfirmNo", func(): _answer(false))
	GameTheme.set_min(panel, Vector2(260, 0))
	GameTheme.apply(panel).rescaled.connect(_fit_buttons)   # theme + rescale on window resize
	_fit_buttons(GameTheme.ui_scale)

func _fit_buttons(scale: int) -> void:
	for b: Button in [yes_btn, no_btn]:
		b.custom_minimum_size.y = maxf(maxf(BTN_ART.y * scale, TOUCH_PX), LandingPicker.thumb(b) * scale)   # (a narrow window: 28 px)

func _btn(parent: Node, n: String, cb: Callable) -> Button:
	var b := Button.new()
	b.name = n
	b.theme_type_variation = &"GameButton"
	GameTheme.set_min(b, BTN_ART)
	GameTheme.set_font(b, 1)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

## Show the question. on_yes / on_no run after it hides (either may be an empty Callable). Esc closes it and runs
## on_esc (empty = only close: Esc never picks an answer that quits or stops something).
func ask(title: String, body: String, yes_text: String, no_text: String, on_yes: Callable, on_no: Callable,
		on_esc := Callable()) -> void:
	title_label.text = title
	body_label.text = body
	body_label.visible = body != ""
	yes_btn.text = yes_text
	no_btn.text = no_text
	_on_yes = on_yes
	_on_no = on_no
	_on_esc = on_esc
	if is_inside_tree():
		GameTheme.hide_tooltips(get_tree().root)   # the pressed button's own tip lay over the heading
		if not get_tree().node_added.is_connected(_on_node_added):
			get_tree().node_added.connect(_on_node_added)
	visible = true
	_fit_buttons(GameTheme.ui_scale)           # the window may be narrower than when this was built
	yes_btn.grab_focus()

## space-small-3b: a move of the pointer right after the press starts the pressed button's tooltip again, under the open question:
## the viewport makes it a second later as a new popup. While the question is up such a popup goes as soon as it shows.
func _on_node_added(n: Node) -> void:
	var tip := n as PopupPanel
	if tip != null and tip.theme_type_variation == &"TooltipPanel":
		tip.visibility_changed.connect(_drop_tip.bind(tip))

func _drop_tip(tip: PopupPanel) -> void:
	if visible and tip.visible:
		tip.hide()                              # never freed: the viewport holds it

func is_open() -> bool:
	return visible

func _answer(yes: bool) -> void:
	_close(_on_yes if yes else _on_no)

func _close(cb: Callable) -> void:
	if not visible:
		return
	visible = false
	if is_inside_tree() and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)
	_on_yes = Callable()
	_on_no = Callable()
	_on_esc = Callable()
	if cb.is_valid():
		cb.call()

## Esc = neither answer: close (and on_esc).
func cancel() -> void:
	_close(_on_esc)

func _input(e: InputEvent) -> void:
	if visible and e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		cancel()
