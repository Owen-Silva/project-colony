extends PanelContainer
## SPACE: the panel of a ship of mine that stands in the open (it landed where no launch pad was). It takes the building
## panel's place and shows the same four buttons as a pad with a ready rocket: Load, Where to, Launch, Go up.
## game/space_ui.gd owns it, opens it (right click on the ship, or "Show ship" on the travel map) and refreshes it.

const GT = preload("res://ui/game_theme.gd")
const PadPanel = preload("res://ui/pad_panel.gd")
const NO_FUEL := "It has no fuel left. Take a rocket on a launch pad to fly."
const FUEL := "It has fuel for one flight."
const RENAME_TIP := "Click to give the ship another name"

signal rename_pressed

var ship := 0                         # the ship's id, 0 = closed
var title: Label
var place: Label
var row
var close_btn: Button
var _hud

func setup(hud) -> void:
	_hud = hud
	name = "ShipCard"
	theme_type_variation = &"GamePanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	visible = false
	var v := VBoxContainer.new()
	GT.set_sep(v, 3)
	add_child(v)
	var top := HBoxContainer.new()
	GT.set_sep(top, 3)
	v.add_child(top)
	title = Label.new()
	title.name = "ShipTitle"
	title.theme_type_variation = &"PanelTitle"
	GT.set_font(title, 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.mouse_filter = Control.MOUSE_FILTER_STOP
	title.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	title.tooltip_text = RENAME_TIP
	title.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			title.accept_event()
			rename_pressed.emit())
	top.add_child(title)
	close_btn = Button.new()
	close_btn.name = "ShipClose"
	close_btn.text = "x"
	close_btn.tooltip_text = "Close (Esc)"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.theme_type_variation = &"GameButton"
	GT.set_font(close_btn, 1)
	close_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close_btn.pressed.connect(close)
	top.add_child(close_btn)
	place = Label.new()
	place.name = "ShipPlace"
	GT.set_font(place, 1)
	place.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(place, Vector2(PadPanel.WRAP, 0))
	v.add_child(place)
	row = PadPanel.new()
	row.name = "ShipFlight"
	v.add_child(row)

func is_open() -> bool:
	return visible

func close() -> void:
	ship = 0
	visible = false

## `r` = the ship's row (Universe.ship), `where` = the planet's name.
func show_ship(sim, r: Dictionary, where: String) -> void:
	ship = int(r.id)
	_write(title, String(r.name))
	_write(place, "It stands on %s. %s" % [where, FUEL if r.fuel else NO_FUEL])
	row.show_ship(sim, -ship)
	visible = true
	_place()

func _write(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t

func _place() -> void:
	var tops: Array = [_hud.top_rect()] + _hud.badge_rects()
	var mm = _hud._extra
	if mm != null and mm.is_visible_in_tree():
		tops.append(mm.get_global_rect())
	var sz := get_combined_minimum_size()
	var p: Vector2 = _hud.panel_spot(_hud.root.size, sz, tops, _hud.bottom_rect())
	if position != p:
		position = p
	if size != sz:
		size = sz
