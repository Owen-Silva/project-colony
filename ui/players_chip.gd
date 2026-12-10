extends PanelContainer
## Multiplayer: the HUD's players chip (lane mp-ui-s4): one colour dot per player (dimmed when offline) and
## "<n>/6 online". A click opens the Players panel (ui/players_panel.gd). Built by ui/hud.gd; redrawn only by
## show_roster() (the HUD calls it on roster_changed), never per frame. Hidden in single player.

signal pressed

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")

const DOT_ART := Vector2(6, 6)

var dots: HBoxContainer
var label: Label
var builds := 0                      # redraws (tests: never per frame)
var shown_online := 0

func _init() -> void:
	name = "PlayersChip"
	theme_type_variation = &"GameTooltip"
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Players in this world (click for the list)"
	var h := EUI.hbox(self, 3)
	dots = EUI.hbox(h, 1)
	dots.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label = EUI.label(h, "")
	label.name = "Online"
	visible = false

## Redraw from players_info() rows ([{pid, color, online, ...}]).
func show_roster(list: Array) -> void:
	builds += 1
	EUI.clear(dots)
	for p in list:
		var d := PlayersPanel.swatch(PlayersPanel.color_of(p), bool(p.get("online", false)))
		d.name = "Dot_%d" % int(p.get("pid", 0))
		GameTheme.set_min(d, DOT_ART)
		dots.add_child(d)
	shown_online = PlayersPanel.online_count(list)
	label.text = "%d/%d online" % [shown_online, PlayersPanel.MAX_PLAYERS]

func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		pressed.emit()
		accept_event()
