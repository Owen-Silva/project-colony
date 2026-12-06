extends HBoxContainer
## Carved-wood number stepper for the economy screens (no stock Godot slider/spinbox look):
##   [-]  plaque "12.5%"  [+]   (Shift-click = 10 steps). `changed(value)` fires on every step.
## Value is an int in the caller's unit (bp, mills, units); `fmt` turns it into the plaque text.
##   var st = EconStepper.new(); st.setup(1500, 100, 0, 6000, func(v): return EUI.pct(v)); parent.add_child(st)
##   st.changed.connect(func(v): ...); st.set_value(v) (no signal); st.value

signal changed(value: int)

const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")

var value := 0
var step := 1
var lo := 0
var hi := 100
var fmt: Callable
var minus: Button
var plus: Button
var plaque: Label
var _plaque_box: PanelContainer

func _init() -> void:
	GameTheme.set_sep(self, 1)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	minus = _btn("-")
	minus.name = "Minus"
	_plaque_box = PanelContainer.new()
	_plaque_box.theme_type_variation = &"ResourceBar"
	_plaque_box.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_plaque_box)
	plaque = Label.new()
	GameTheme.set_font(plaque, 1)
	plaque.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plaque.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	plaque.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_plaque_box.add_child(plaque)
	plus = _btn("+")
	plus.name = "Plus"
	minus.pressed.connect(func(): nudge(-1))
	plus.pressed.connect(func(): nudge(1))
	set_plaque_width(44)

func _btn(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(15, 15))
	add_child(b)
	return b

## Configure without emitting.
func setup(v: int, p_step: int, p_lo: int, p_hi: int, p_fmt: Callable = Callable()) -> void:
	step = maxi(1, p_step)
	lo = p_lo
	hi = maxi(p_lo, p_hi)
	fmt = p_fmt
	set_value(v)

func set_plaque_width(art_w: int) -> void:
	GameTheme.set_min(_plaque_box, Vector2(art_w, 0))

## Set without emitting (snapshot refresh).
func set_value(v: int) -> void:
	value = clampi(v, lo, hi)
	_show()

## One step (x10 with Shift held); emits changed when the value moved.
func nudge(dir: int) -> void:
	var n := 10 if Input.is_key_pressed(KEY_SHIFT) else 1
	var v := clampi(value + dir * step * n, lo, hi)
	if v == value:
		return
	value = v
	_show()
	changed.emit(value)

func set_disabled(off: bool) -> void:
	minus.disabled = off
	plus.disabled = off

func _show() -> void:
	plaque.text = String(fmt.call(value)) if fmt.is_valid() else str(value)
	minus.disabled = value <= lo
	plus.disabled = value >= hi
